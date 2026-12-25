#!/usr/bin/python3 -I
"""Checks Scripts/sync.py against temporary repositories on this disk. No network, no sign-in, nothing of the real project."""
import importlib.util, io, contextlib, json, os, subprocess, sys, tempfile, threading
from pathlib import Path
spec = importlib.util.spec_from_file_location("sync", Path(__file__).resolve().parent / "sync.py"); sync = importlib.util.module_from_spec(spec); spec.loader.exec_module(sync)
passed, failed = 0, []
ME = {"GIT_AUTHOR_NAME": "Somebody Private", "GIT_AUTHOR_EMAIL": "private@home.invalid", "GIT_COMMITTER_NAME": "Somebody Private", "GIT_COMMITTER_EMAIL": "private@home.invalid"}
def check(name, ok, note=""):
    global passed
    if ok: passed += 1
    else: failed.append(f"{name} {note}")

class Host:
    """Stands in for GitHub: a bare repository in a temporary folder."""
    def __init__(self, base): self.base = base; self.there = True; self.private = True; self.login = "owner"; self.kind = True; self.made = 0; self.signed_in = True
    def __call__(self): return self
    def owner(self):
        if not self.signed_in: raise sync.Stop("not-signed-in")
        return self.login, "1+owner@users.noreply.github.com"
    def bare(self): return self.base / "github.git"
    def create(self, o, n): self.made += 1; self.there = True; subprocess.run(["/usr/bin/git", "init", "--quiet", "--bare", "-b", "main", str(self.bare())], check=True)
    def repository(self, o, n): return {"url": str(self.bare()), "page": "https://example.invalid/owner/Glide", "private": self.private, "owner": "owner", "personal": self.kind, "fork": False} if self.there else None
    def credentials(self): return []

class World:
    def __init__(self, connected=True):
        self.t = tempfile.TemporaryDirectory(prefix="glide-sync-test-"); b = Path(self.t.name).resolve(); self.root = b / "Project With Spaces"; self.root.mkdir(); self.host = Host(b); self.host.there = False; self.tested = []; self.during = None; self.broken = False
        self.git("init", "--quiet", "-b", "work"); self.git("config", "user.name", ME["GIT_AUTHOR_NAME"]); self.git("config", "user.email", ME["GIT_AUTHOR_EMAIL"])
        for p, s in {"Sources/a.swift": "let a = 1\n", "Sources/old.swift": "let old = 1\n", "README.md": "# Glide\n", ".gitignore": "Releases/\n", "notes/private.md": "see /Users/" + "someone/secret\n", "Scripts/sync.json": json.dumps({"repository": "Glide", "include": ["Sources/", "README.md", ".gitignore", "Scripts/"], "exclude": []})}.items(): self.write(p, s)
        self.git("add", "--", "."); self.git("commit", "--quiet", "-m", "history with a private file"); self.sync = sync.Sync(self.root, b / "Copy", self.host, self.test)
        if connected: self.run(lambda: self.sync.push("first", connecting=True)); assert not self.stopped, self.stopped
    def git(self, *a): return sync.git(self.root, *a)
    def write(self, p, s): f = self.root / p; f.parent.mkdir(parents=True, exist_ok=True); f.write_text(s)
    def test(self, where):
        self.tested.append({str(p.relative_to(where)): p.read_text() for p in where.rglob("*") if p.is_file()})
        if self.during: self.during()
        if self.broken: raise sync.Stop("tests-failed")
    def run(self, f):
        self.stopped = None; self.out = io.StringIO(); self.value = None
        with contextlib.redirect_stdout(self.out):
            try: self.value = f()
            except sync.Stop as s: self.stopped = s.kind; self.why = str(s)
        return self.stopped
    def push(self, *a, **k): return self.run(lambda: self.sync.push(*a, **k))
    def remote(self, *a): return sync.git(self.host.bare(), *a) if self.host.bare().exists() else ""
    def head(self): return self.remote("rev-parse", "refs/heads/main").strip()
    def files(self): return self.remote("ls-tree", "-r", "--name-only", "main").split()
def stops(name, w, kind, *a, **k):
    before = w.head() if w.host.there and w.host.bare().exists() else None; w.push(*a, **k); after = w.head() if before else None
    check(name, w.stopped == kind and before == after, f"{w.stopped}: {getattr(w, 'why', '')}")

def first():
    w = World(connected=False); check("nothing exists yet", w.push("x") == "no-repository"); w.push("first", connecting=True); check("connecting makes one repository", w.stopped is None and w.host.made == 1, w.stopped)
    check("only the list goes", w.files() == [".gitignore", "README.md", "Scripts/sync.json", "Sources/a.swift", "Sources/old.swift"], w.files()); check("with one fresh commit", w.remote("rev-list", "--all", "--count").strip() == "1"); check("one branch and no tags", w.remote("for-each-ref", "--format=%(refname)").split() == ["refs/heads/main"])
    log = w.remote("log", "--all", "--format=%an %ae %cn %ce"); check("no private name or address", "rivate" not in log and "users.noreply" in log, log); check("the answer is the commit there", w.value == w.head() and "https://" in w.out.getvalue())
def clean():
    w = World(); h = w.head(); w.push("nothing new"); check("a clean tree sends nothing new", w.stopped is None and w.head() == h and w.value == h and "UP TO DATE" in w.out.getvalue(), w.stopped); w.git("tag", "v9"); w.git("branch", "extra"); w.write("Sources/a.swift", "let a = 2\n"); w.push("change", ["Sources/a.swift"]); check("a change arrives as an ordinary commit", w.stopped is None and w.remote("rev-list", "--count", "main").strip() == "2" and w.remote("rev-parse", "main^").strip() == h, w.stopped); check("tags and branches stay", w.remote("for-each-ref", "--format=%(refname)").split() == ["refs/heads/main"]); check("the tested files are the sent files", w.tested[-1]["Sources/a.swift"] == w.remote("show", "main:Sources/a.swift"))
def new_file():
    w = World(); w.write("Sources/b.swift", "let b = 1\n"); w.write("Sources/not named.swift", "x\n"); w.push("add b", ["Sources/b.swift"]); check("a new file goes when named", w.stopped is None and "Sources/b.swift" in w.files(), w.stopped); check("one that wasn't named stays", len(w.files()) == 6 and "??" in w.git("status", "--porcelain")); stops("an unknown path", w, "unknown-path", "m", ["Sources/none.swift"]); stops("a pattern isn't a path", w, "unknown-path", "m", ["*"]); stops("nor is the folder above", w, "unknown-path", "m", ["../x"])
def pictures():
    w = World(); w.write("Sources/screen.png", "png"); stops("a screenshot is refused", w, "private-content", "m", ["Sources/screen.png"]); check("and not committed here either", "??" in w.git("status", "--porcelain")); w.write("Releases/x.swift", "x"); stops("an ignored file can't be named", w, "unknown-path", "m", ["Releases/x.swift"]); w.write("notes/pic.png", "png"); w.push("local only", ["notes/pic.png"]); check("a file outside the list is committed here and stays here", w.stopped is None and "notes/pic.png" not in w.files(), w.stopped)
def secrets():
    for n, s in {"a token": "ghp_" + "a" * 30, "a key": "-----BEGIN " + "PRIVATE KEY-----", "a home path": "/Users/" + "someone/x", "an address": "someone@" + "school.edu", "a password": 'password = "' + 'hunter2hunter2"'}.items():
        w = World(); w.write("Sources/s.swift", "// one\n// " + s + "\n"); stops(n + " is refused", w, "private-content", "m", ["Sources/s.swift"]); check(n + " is named by place, not shown", "Sources/s.swift:2" in w.why and s not in w.why + w.out.getvalue())
    w = World(); w.write("Sources/s.swift", "// ghp_" + "b" * 30 + "\n"); w.git("add", "--", "Sources/s.swift"); w.git("commit", "--quiet", "-m", "slipped in"); stops("one already committed is caught too", w, "private-content", "m"); w.write(".env", "A=1"); stops("a settings file with secrets", w, "private-content", "m")
def staged():
    w = World(); w.write("Sources/a.swift", "let a = 3\n"); w.write("README.md", "# other work\n"); w.git("add", "--", "README.md"); stops("unrelated staged work", w, "unrelated-staged", "m", ["Sources/a.swift"]); check("it stays staged", "M  README.md" in w.git("status", "--porcelain")); w.push("both", ["Sources/a.swift", "README.md"]); check("named, it goes", w.stopped is None, w.stopped)
    d = World(); (d.root / "Sources/old.swift").unlink(); stops("a deletion must be said", d, "deletion", "m", ["Sources/old.swift"]); d.push("remove old", [], ["Sources/old.swift"]); check("said, it goes", d.stopped is None and "Sources/old.swift" not in d.files(), d.stopped)
    m = World(); (m.root / ".git/MERGE_HEAD").write_text(m.git("rev-parse", "HEAD")); stops("a merge under way", m, "unfinished", "m")
def remotes():
    w = World(); sync.git(w.sync.copy, "remote", "set-url", "origin", "/somewhere/else"); w.write("Sources/a.swift", "2\n"); stops("another address", w, "wrong-remote", "m", ["Sources/a.swift"]); p = World(); p.host.private = False; stops("a public repository", p, "public", "m"); o = World(); o.host.login = "someone"; stops("another owner", o, "wrong-owner", "m"); g = World(); g.host.kind = False; stops("an organization", g, "wrong-owner", "m"); e = World(); (e.sync.copy / "README.md").write_text("edited in the copy"); stops("edits in the copy", e, "copy-changed", "m")
    s = World(); s.host.signed_in = False; s.write("Sources/a.swift", "2\n"); stops("not signed in", s, "not-signed-in", "m", ["Sources/a.swift"]); check("nothing was committed for it", " M Sources/a.swift" in s.git("status", "--porcelain")); v = World(); v.during = lambda: setattr(v.host, "private", False); stops("made public meanwhile", v, "public", "m")
    n = World(); n.host.base = n.host.base / "gone"; check("an unreachable or moved repository", n.push("m") == "wrong-remote", n.stopped)
def rejected():
    w = World(); h = w.host.bare() / "hooks/pre-receive"; h.parent.mkdir(exist_ok=True); h.write_text("#!/bin/sh\necho denied by policy >&2\nexit 1\n"); h.chmod(0o755); w.write("Sources/a.swift", "let a = 4\n"); stops("a refused push", w, "rejected", "m", ["Sources/a.swift"]); h.unlink(); w.push("again"); check("the next one brings it", w.stopped is None and "4" in w.remote("show", "main:Sources/a.swift"), w.stopped)
def concurrent():
    w = World(); w.write("Sources/a.swift", "let a = 5\n"); w.during = lambda: w.write("Sources/a.swift", "let a = 6\n"); stops("edits during the tests", w, "changed-meanwhile", "m", ["Sources/a.swift"]); w.during = None; w.push("now", ["Sources/a.swift"]); check("the next run sends both", w.stopped is None and "6" in w.remote("show", "main:Sources/a.swift"), w.stopped)
    b = World(); b.broken = True; b.write("Sources/a.swift", "bad\n"); stops("failing tests", b, "tests-failed", "m", ["Sources/a.swift"])
def diverged():
    w = World(); other = w.host.base / "other"; subprocess.run(["/usr/bin/git", "clone", "--quiet", str(w.host.bare()), str(other)], check=True, capture_output=True); (other / "README.md").write_text("someone else\n"); subprocess.run(["/usr/bin/git", "-C", str(other), "commit", "--quiet", "-am", "elsewhere"], check=True, env={**os.environ, **ME}); subprocess.run(["/usr/bin/git", "-C", str(other), "push", "--quiet"], check=True, capture_output=True)
    w.write("Sources/a.swift", "let a = 7\n"); stops("a repository that moved on", w, "diverged", "m", ["Sources/a.swift"]); c = World(connected=False); c.host.create("o", "n"); subprocess.run(["/usr/bin/git", "-C", str(other), "push", "--quiet", str(c.host.bare()), "HEAD:main"], check=True, capture_output=True); stops("a repository that already has something", c, "diverged", "m", connecting=True)
    l = World(); import shutil; shutil.rmtree(l.sync.copy); l.write("Sources/a.swift", "let a = 8\n"); l.push("copy was lost", ["Sources/a.swift"]); check("a lost copy is fetched again", l.stopped is None and l.remote("rev-list", "--count", "main").strip() == "2", l.stopped)
def text():
    w = World(); evil = 'x"; touch /tmp/no $(id) `id`\n--amend -m y'; w.write("Sources/a.swift", "9\n"); w.push(evil, ["Sources/a.swift"]); check("a message is only text", w.stopped is None and w.remote("log", "-1", "--format=%B", "main").strip() == evil, w.stopped); stops("an empty message", w, "usage", " "); link = w.root / "Sources/l.swift"; link.symlink_to("/etc/hosts"); w.git("add", "--", "Sources/l.swift"); w.git("commit", "--quiet", "-m", "link"); stops("a link out of the project", w, "unsafe-file", "m"); src = (Path(__file__).resolve().parent / "sync.py").read_text(); check("no force, all or tags anywhere", not any(x in src for x in ['"--fo' + 'rce-with', '"--al' + 'l", "or', '"--mi' + 'rror', '"--ta' + 'gs"', '"-' + 'A"']))

if __name__ == "__main__":
    parts = [first, clean, new_file, pictures, secrets, staged, remotes, rejected, concurrent, diverged, text]
    for p in parts: p()
    print(f"sync checks: {passed} passed, {len(failed)} failed"); [print("FAIL", f) for f in failed]; print("SYNC CHECKS PASSED" if not failed else "SYNC CHECKS FAILED"); sys.exit(1 if failed else 0)
