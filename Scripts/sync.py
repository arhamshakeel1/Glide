#!/usr/bin/python3 -I
"""Sends the reviewed part of this project to the owner's private GitHub repository. Only when the owner asks.

Usage: sync.py                            say what would be sent. Changes nothing, and uses no network.
       sync.py --push "message" [PATH …]  commit exactly these changed files here, test that commit, send it.
                                          A deleted file has to be named after --delete.
       sync.py --connect                  the first time: make the private repository and send the first version.

The full history of this project stays on this Mac, because it holds private paths, pictures and an address. GitHub gets
a separate copy with its own history, made only from Scripts/sync.json. Nothing here runs by itself: there is no hook,
timer or watcher, and Glide itself never uses the network.
"""
import fnmatch, hashlib, json, os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRANCH = "main"
UNSAFE = ["*.env", ".env*", "*.p12", "*.pfx", "*.key", "*.pem", "*.cer", "*.der", "*.mobileprovision", "*.provisionprofile", "*.keychain*", "*.zip", "*.dmg", "*.tar*", "*.log", "*.xcuserstate", "Layouts.json", "*.glidelayout", "settings.local.json", ".DS_Store"]
PICTURES = ["*.png", "*.jpg", "*.jpeg", "*.heic", "*.gif", "*.tiff", "*.mov", "*.mp4", "*.pdf"]
# Names of rules are printed, never what matched.
SECRETS = {"a private key": r"-----BEGIN [A-Z ]*PRIVATE KEY", "a GitHub token": r"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})", "a cloud key": r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b", "an API key": r"\bsk-[A-Za-z0-9_-]{20,}", "a Slack token": r"\bxox[abprs]-[A-Za-z0-9-]{10,}",
           "a password": r"(?i)\b(?:password|passwd|secret|token|api_key)\s*[:=]\s*[\"'][^\"'\s]{8,}[\"']", "a home folder path": r"/Users/(?!Shared\b|you\b)[A-Za-z0-9._-]+", "an e-mail address": r"\b[A-Za-z0-9._%+-]+@(?!users\.noreply\.github\.com)[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.(?:com|org|net|edu|pk|io|dev|me)\b"}


class Stop(Exception):
    def __init__(self, kind, detail=""): super().__init__(f"{kind}: {detail}" if detail else kind); self.kind = kind


def git(where, *args, data=None, ok=True, env=None):
    e = {"PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin", "HOME": str(Path.home()), "LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0", **(env or {})}
    r = subprocess.run(["/usr/bin/git", "-C", str(where), *map(str, args)], input=data, capture_output=True, env=e, timeout=120)
    if ok and r.returncode: raise Stop("git", f"{args[0]}: " + r.stderr.decode("utf8", "replace").strip()[-300:])
    return r.stdout.decode("utf8", "replace") if ok else r


class GitHub:
    """The real thing, through the official command line tool. It keeps the sign-in, this file never sees it."""
    def __init__(self):
        self.gh = shutil.which("gh", path="/opt/homebrew/bin:/usr/local/bin")
        if not self.gh: raise Stop("not-signed-in", "GitHub's tool isn't installed. Run: brew install gh && gh auth login --hostname github.com --git-protocol https --web")
    def call(self, *a, ok=True):
        r = subprocess.run([self.gh, *a], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60)
        if ok and r.returncode: raise Stop("not-signed-in" if "auth login" in r.stderr else "github", "run: gh auth login --hostname github.com --git-protocol https --web" if "auth login" in r.stderr else r.stderr.strip()[-200:])
        return r
    def owner(self):
        u = json.loads(self.call("api", "user").stdout)
        if u.get("type") != "User": raise Stop("wrong-owner", "this isn't a personal account")
        return u["login"], f"{u['id']}+{u['login']}@users.noreply.github.com"
    def repository(self, owner, name):
        r = self.call("api", f"repos/{owner}/{name}", ok=False)
        if r.returncode: return None if "404" in r.stderr else self.call("api", f"repos/{owner}/{name}")
        j = json.loads(r.stdout); return {"url": j["clone_url"], "page": j["html_url"], "private": j["private"], "owner": j["owner"]["login"], "personal": j["owner"]["type"] == "User", "fork": j["fork"]}
    def create(self, owner, name): self.call("repo", "create", f"{owner}/{name}", "--private", "--description", "Glide, a native macOS trackpad utility")
    def credentials(self): return ["-c", "credential.helper=", "-c", f"credential.helper=!'{self.gh}' auth git-credential"]


class Sync:
    def __init__(self, root=ROOT, copy=None, host=GitHub, tests=None):
        self.root = Path(root); self.copy = Path(copy) if copy else self.root.parent / "Glide GitHub Copy"; self.make_host = host; self.tests = tests or self.project_tests
        if Path(git(self.root, "rev-parse", "--show-toplevel").strip()).resolve() != self.root.resolve(): raise Stop("wrong-root", str(self.root))
        self.plan = json.loads((self.root / "Scripts/sync.json").read_text())

    # What may go
    def wanted(self, path):
        hit = lambda ps: any(path == p or p.endswith("/") and path.startswith(p) for p in ps)
        return hit(self.plan["include"]) and not hit(self.plan["exclude"])
    def snapshot(self, commit, where):
        """Exactly the listed files of one commit, never the folder as it happens to be."""
        out = []
        for line in git(self.root, "ls-tree", "-r", "-z", commit).split("\0"):
            if not line: continue
            meta, path = line.split("\t", 1); mode, _, blob = meta.split()
            if not self.wanted(path): continue
            if mode not in ("100644", "100755"): raise Stop("unsafe-file", f"{path} is a link or a nested repository")
            p = where / path; p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(git(self.root, "cat-file", "blob", blob, ok=False).stdout); p.chmod(0o755 if mode == "100755" else 0o644); out.append(path)
        if not out: raise Stop("nothing", "the list in Scripts/sync.json matches no file")
        return sorted(out)
    @staticmethod
    def review(where, paths):
        """File types, sizes and contents. Says where and which rule, never what."""
        bad = []
        for path in paths:
            name, data = path.rsplit("/", 1)[-1], (where / path).read_bytes()
            if any(fnmatch.fnmatch(name, g) for g in UNSAFE): bad.append(f"{path}: this kind of file is never sent")
            if any(fnmatch.fnmatch(name.lower(), g) for g in PICTURES): bad.append(f"{path}: pictures and recordings stay local")
            if len(data) > 2_000_000: bad.append(f"{path}: larger than 2 MB")
            text = data.decode("utf8", "ignore")
            for rule, rx in SECRETS.items():
                m = re.search(rx, text)
                if m: bad.append(f"{path}:{text.count(chr(10), 0, m.start()) + 1}: looks like {rule}")
        if bad: raise Stop("private-content", "\n  ".join([""] + bad))
    @staticmethod
    def project_tests(where):
        """The two offline suites, on the snapshot itself. They don't depend on each other, so they run side by side."""
        (where / ".build").mkdir(exist_ok=True)
        ps = [subprocess.Popen(["/usr/bin/python3", "-I", str(where / "Scripts" / s), *a], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, text=True) for s, a in [("gate.py", ["glide"]), ("update_test.py", [])]]
        for p, mark in zip(ps, ["GATE PASSED", "UPDATE CHECKS PASSED"]):
            try: text = p.communicate(timeout=240)[0]
            except subprocess.TimeoutExpired: [q.kill() for q in ps]; raise Stop("tests-failed", "took too long")
            if p.returncode or mark not in text: raise Stop("tests-failed", text[-400:])
            print("  " + [l for l in text.splitlines() if mark in l][0])

    # The state of the project
    def changes(self):
        """Path to state, from git's own machine readable list."""
        parts, out, i = git(self.root, "status", "--porcelain=v1", "-z", "--untracked-files=all").split("\0"), {}, 0
        while i < len(parts):
            if parts[i]:
                out[parts[i][3:]] = parts[i][:2]
                if parts[i][0] in "RC": i += 1
            i += 1
        return out
    def fingerprint(self): return hashlib.sha256((git(self.root, "rev-parse", "HEAD") + git(self.root, "status", "--porcelain=v1", "-z") + git(self.root, "diff", "HEAD")).encode()).hexdigest()
    def ready(self):
        g = Path(git(self.root, "rev-parse", "--absolute-git-dir").strip())
        for f in ("MERGE_HEAD", "rebase-merge", "rebase-apply", "CHERRY_PICK_HEAD", "REVERT_HEAD"):
            if (g / f).exists(): raise Stop("unfinished", "a merge or rebase is under way")
    def commit(self, message, paths, deleted):
        ch = self.changes(); named = set(paths) | set(deleted)
        if any("U" in s or s in ("AA", "DD") for s in ch.values()): raise Stop("conflict", "resolve the conflicts first")
        staged = sorted(p for p, s in ch.items() if s[0] not in " ?" and p not in named)
        if staged: raise Stop("unrelated-staged", ", ".join(staged[:5]) + ". Unstage these, or name them")
        for p in named:
            if p.startswith(("/", ":")) or ".." in p.split("/") or p not in ch: raise Stop("unknown-path", p)
        gone = sorted(p for p in paths if "D" in ch[p]); wrong = sorted(p for p in deleted if "D" not in ch[p])
        if gone or wrong: raise Stop("deletion", ", ".join(gone or wrong) + (" was deleted. Name it after --delete" if gone else " isn't deleted"))
        if not named: return
        with tempfile.TemporaryDirectory() as t:       # looked at before it is committed anywhere
            for p in paths:
                if self.wanted(p): (Path(t) / p).parent.mkdir(parents=True, exist_ok=True); shutil.copyfile(self.root / p, Path(t) / p, follow_symlinks=False)
            self.review(Path(t), [p for p in paths if self.wanted(p)])
        git(self.root, "--literal-pathspecs", "add", "--", *sorted(named))
        if set(filter(None, git(self.root, "diff", "--cached", "--name-only", "--no-renames", "-z").split("\0"))) != named: raise Stop("unrelated-staged", "something else was staged meanwhile")
        git(self.root, "commit", "--quiet", "-F", "-", data=message.encode())

    # GitHub
    def check_remote(self, host, connecting):
        owner, mail = host.owner(); want = self.plan["repository"]; r = host.repository(owner, want)
        if r is None:
            if not connecting: raise Stop("no-repository", f"{owner}/{want} doesn't exist. Use --connect once")
            host.create(owner, want); r = host.repository(owner, want)
            if r is None: raise Stop("no-repository", "it was not created")
        if r["owner"] != owner or not r["personal"] or r["fork"]: raise Stop("wrong-owner", r["owner"])
        if not r["private"]: raise Stop("public", f"{owner}/{want} is public. Nothing was sent")
        return owner, mail, r
    def open_copy(self, host, r, connecting):
        c = self.copy
        if not c.exists():
            c.mkdir(); git(c, "init", "--quiet", "-b", BRANCH); git(c, "remote", "add", "origin", r["url"])
        if git(c, "remote").split() != ["origin"] or git(c, "remote", "get-url", "--all", "--push", "origin").split() != [r["url"]]: raise Stop("wrong-remote", "the copy points somewhere else")
        if git(c, "status", "--porcelain"): raise Stop("copy-changed", f"{c.name} has edits of its own")
        heads = dict(reversed(l.split("\t")) for l in self.net(host, "ls-remote", "--heads", "origin").splitlines() if l)
        there = heads.get(f"refs/heads/{BRANCH}"); here = git(c, "rev-parse", "--verify", "--quiet", "HEAD", ok=False).stdout.decode().strip() or None
        if heads and there is None: raise Stop("diverged", f"the repository has branches but no {BRANCH}")
        if there != here:
            if there and here is None and connecting is False:
                self.net(host, "fetch", "--quiet", "--no-tags", "origin", f"refs/heads/{BRANCH}:refs/remotes/origin/{BRANCH}"); git(c, "checkout", "--quiet", "-B", BRANCH, there); return there
            if here and there and not git(c, "cat-file", "-e", there, ok=False).returncode and not git(c, "merge-base", "--is-ancestor", there, here, ok=False).returncode: return there      # an earlier push didn't arrive
            if there is None and here and connecting: return None
            raise Stop("diverged", "GitHub has commits this Mac doesn't know. Nothing was sent")
        return there
    def net(self, host, *a):
        r = git(self.copy, *host.credentials(), *a, ok=False)
        if r.returncode:
            e = r.stderr.decode("utf8", "replace")
            if re.search(r"rejected|non-fast-forward|fetch first|denied by|hook declined", e): raise Stop("rejected", "GitHub didn't accept it. Nothing was overwritten")
            if re.search(r"Authentication|could not read Username|403|401", e): raise Stop("not-signed-in", "run: gh auth login --hostname github.com --git-protocol https --web")
            raise Stop("network", re.sub(r"https://[^@\s]*@", "https://", e.strip())[-200:])
        return r.stdout.decode("utf8", "replace")

    def look(self):
        self.ready(); ch = self.changes()
        with tempfile.TemporaryDirectory() as t: files = self.snapshot("HEAD", Path(t)); self.review(Path(t), files)
        print(f"{len(files)} files of commit {git(self.root, 'rev-parse', '--short=9', 'HEAD').strip()} may be sent. None looks private.")
        for p, s in sorted(ch.items()): print(f"  not committed ({s.strip()}): {p}{'' if self.wanted(p) else '   stays local'}")
    def push(self, message, paths=(), deleted=(), connecting=False):
        if not message.strip(): raise Stop("usage", "a message is needed")
        self.ready(); host = self.make_host(); owner, mail, r = self.check_remote(host, connecting); there_before = self.open_copy(host, r, connecting)
        self.commit(message, list(paths), list(deleted)); before = self.fingerprint(); head = git(self.root, "rev-parse", "HEAD").strip()
        with tempfile.TemporaryDirectory(prefix="glide-sync-") as t:
            t = Path(t).resolve(); files = self.snapshot(head, t); self.review(t, files); kept = {f: (t / f).read_bytes() for f in files}; print(f"testing {len(files)} files of {head[:9]}", flush=True); self.tests(t)
            if self.fingerprint() != before: raise Stop("changed-meanwhile", "the project was edited during the tests. Nothing was sent")
            if any((t / f).read_bytes() != b for f, b in kept.items()): raise Stop("changed-meanwhile", "a test changed the files")
            c = self.copy; old = set(filter(None, git(c, "ls-files", "-z").split("\0"))); drop = sorted(old - set(files))
            known = {l for l in git(self.root, "log", "--diff-filter=D", "--no-renames", "--name-only", "--format=").splitlines() if l} | {p for p in old if not self.wanted(p)}
            if set(drop) - known: raise Stop("deletion", "missing for no known reason: " + ", ".join(sorted(set(drop) - known)[:5]))
            for f in files: (c / f).parent.mkdir(parents=True, exist_ok=True); (c / f).write_bytes(kept[f]); (c / f).chmod((t / f).stat().st_mode & 0o777)
            if drop: git(c, "--literal-pathspecs", "rm", "--quiet", "--", *drop)
            git(c, "--literal-pathspecs", "add", "--force", "--", *files)
            if git(c, "ls-files", "-z").split("\0")[:-1] != sorted(files, key=lambda f: f.encode()): raise Stop("copy-changed", "the copy holds something else")
            self.review(c, files)
            if git(c, "diff", "--cached", "--name-only"):
                who = {"GIT_AUTHOR_NAME": owner, "GIT_AUTHOR_EMAIL": mail, "GIT_COMMITTER_NAME": owner, "GIT_COMMITTER_EMAIL": mail}
                print(git(c, "diff", "--cached", "--stat").rstrip()); git(c, "commit", "--quiet", "--no-verify", "-F", "-", data=message.encode(), env=who)
        self.check_remote(host, False); sha = git(self.copy, "rev-parse", "HEAD").strip()
        if sha == there_before: print(f"UP TO DATE {sha}\n{r['page']} (private, checked)"); return sha
        self.net(host, "push", "--no-follow-tags", "origin", f"{sha}:refs/heads/{BRANCH}")
        there = self.net(host, "ls-remote", "origin", f"refs/heads/{BRANCH}").split()
        if not there or there[0] != sha: raise Stop("not-verified", "GitHub shows another commit")
        print(f"SENT {sha}\n{r['page']} (private, checked)"); return sha


def main(argv):
    if argv == []: return Sync().look()
    if argv == ["--connect"]: return Sync().push("Glide: first reviewed version", connecting=True)
    if len(argv) >= 2 and argv[0] == "--push":
        rest = argv[2:]; i = rest.index("--delete") if "--delete" in rest else len(rest); return Sync().push(argv[1], rest[:i], rest[i + 1:])
    raise Stop("usage", __doc__)


if __name__ == "__main__":
    try: main(sys.argv[1:])
    except Stop as s: print(f"SYNC STOPPED  {s}", file=sys.stderr); sys.exit(1)
