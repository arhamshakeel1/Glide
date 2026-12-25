#!/usr/bin/python3 -I
"""Installs the newest Glide from Releases. For the owner to run by hand, never from another program.

Usage: update.py            check the new build, ask Glide to quit, swap the app. Glide stays closed afterwards
       update.py --check    say what would happen and change nothing
No password, no network. Settings and layouts aren't touched. The version you had is always kept in Recovery. Nothing
is put in the Trash, no program is forced to quit, and Glide isn't opened for you.
"""
import hashlib, json, os, plistlib, re, shutil, signal, stat, subprocess, sys, time
from collections import namedtuple
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RELEASES, RECOVERY, PIN = ROOT / "Releases", ROOT / "Recovery", ROOT / "Scripts" / "gate" / "signing.txt"
INSTALLED, IDENTIFIER, PROGRAM = Path("/Applications/Glide.app"), "app.glide.trackpad", "Contents/MacOS/Glide"
RELEASE_NAME = re.compile(r"Glide-(\d+\.\d+\.\d+)-[0-9a-f]{9}")
Process = namedtuple("Process", "pid uid started path")
Candidate = namedtuple("Candidate", "app build name facts")


class Problem(Exception): pass


class Host:
    """Everything that reads or changes the Mac. Tests replace the whole object."""
    def kind(self, p):
        """'missing', 'file', 'folder', 'link' or 'other', without following links."""
        try: m = os.lstat(p).st_mode
        except FileNotFoundError: return "missing"
        return "link" if stat.S_ISLNK(m) else "folder" if stat.S_ISDIR(m) else "file" if stat.S_ISREG(m) else "other"
    def mark(self, p): s = os.lstat(p); return (s.st_dev, s.st_ino)
    def volume(self, p): return os.stat(p).st_dev
    def real(self, p): return Path(os.path.realpath(p))
    def names(self, p): return sorted(os.listdir(p))
    def read(self, p): return Path(p).read_bytes()
    def folder(self, p): os.mkdir(p, 0o700)
    def write(self, p, text):
        with open(p, "x") as f: f.write(text)
    def copy(self, a, b): self.tool("/usr/bin/ditto", a, b)
    def rename(self, a, b): os.rename(a, b)
    def remove(self, p): shutil.rmtree(p)
    def tool(self, *a):
        r = subprocess.run([str(x) for x in a], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60)
        if r.returncode: raise Problem(f"{Path(str(a[0])).name} failed: {(r.stderr or r.stdout).strip()[-300:]}")
        return r.stdout + r.stderr
    def satisfies(self, app, requirement):
        """macOS checks the signature against a rule from outside the app, not against what the app says about itself."""
        self.tool("/usr/bin/codesign", "--verify", "--strict", "--deep", *([f"-R={requirement}"] if requirement else []), app)
    def cdhash(self, app):
        m = re.search(r"^CDHash=([0-9a-f]{40})$", self.tool("/usr/bin/codesign", "-dvvvv", app), re.M)
        if not m: raise Problem(f"{app} has no readable code hash")
        return m.group(1)
    def _ps(self, *a):
        # Exit 1 with no output means no such process. Anything else unexpected stops the update.
        r = subprocess.run(["/bin/ps", *a, "-o", "pid=,uid=,lstart=,comm="], capture_output=True, text=True, env={"LC_ALL": "C"}, stdin=subprocess.DEVNULL, timeout=20)
        if r.returncode and (r.returncode != 1 or r.stdout.strip() or r.stderr.strip()): raise Problem("the list of running programs couldn’t be read")
        out = []
        for l in r.stdout.splitlines():
            m = re.fullmatch(r"\s*(\d+)\s+(\d+)\s+(\w{3} \w{3}\s+\d+ [\d:]{8} \d{4})\s+(.*)", l)
            if m: out.append(Process(int(m.group(1)), int(m.group(2)), m.group(3), m.group(4)))
        return out
    def processes(self): return [p for p in self._ps("-ax") if p.path.endswith("/Glide.app/" + PROGRAM)]
    def process(self, pid): return next(iter(self._ps("-p", str(pid))), None)
    def ask_to_quit(self, pid): os.kill(pid, signal.SIGTERM)
    def user(self): return os.getuid()
    def sleep(self, s): time.sleep(s)
    def stamp(self): return time.strftime("%Y%m%d-%H%M%S")


def pin(host):
    """The certificate every build must carry. No certificate on record means no update."""
    if host.kind(PIN) != "file": raise Problem("the signing record is missing, so no build can be trusted")
    try: lines = [l.split("#")[0].strip() for l in host.read(PIN).decode("utf8").splitlines()]
    except UnicodeDecodeError: raise Problem("the signing record is unreadable")
    lines = [l for l in lines if l]
    if len(lines) != 1 or not re.fullmatch(r"[0-9A-F]{40}", lines[0]): raise Problem("the signing record is damaged")
    return lines[0]


def requirement(p): return f'identifier "{IDENTIFIER}" and certificate leaf = H"{p.lower()}"'


def about(host, app):
    """(build, version) of a plain folder that says it is Glide."""
    if host.kind(app) != "folder" or host.kind(app / "Contents") != "folder" or host.kind(app / "Contents/Info.plist") != "file": raise Problem(f"{app} isn’t an ordinary app folder")
    try: p = plistlib.loads(host.read(app / "Contents/Info.plist")); build, name = int(p["CFBundleVersion"]), str(p["CFBundleShortVersionString"])
    except Exception: raise Problem(f"{app} has no readable version")
    if p.get("CFBundleIdentifier") != IDENTIFIER: raise Problem(f"{app} isn’t Glide")
    return build, name


def plain(host, folder):
    for n in host.names(folder):
        k = host.kind(folder / n)
        if k == "folder": plain(host, folder / n)
        elif k != "file": raise Problem(f"{folder / n} is a link or something unusual")


def print_of(host, app): return hashlib.sha256(host.read(app / PROGRAM)).hexdigest(), host.cdhash(app)


def verify(host, app, want, rule):
    """The same checks for the source, the copy and the installed result."""
    if about(host, app) != (want.build, want.name): raise Problem(f"{app} is a different version than its record")
    plain(host, app); host.satisfies(app, rule)
    if print_of(host, app) != (want.facts["executable_sha256"], want.facts["cdhash"]): raise Problem(f"{app} doesn’t match its build record")


def newest(host, rule):
    """The highest build number, and only that one. If it fails a check the update stops instead of trying another."""
    if host.kind(RELEASES) != "folder" or host.real(RELEASES) != RELEASES: raise Problem("Releases isn’t an ordinary folder")
    found = []
    for n in host.names(RELEASES):
        d = RELEASES / n
        if n == ".DS_Store": continue
        if host.kind(d) != "folder" or not RELEASE_NAME.fullmatch(n): raise Problem(f"{d} doesn’t belong in Releases")
        if host.kind(d / "Glide.app") == "missing": continue        # moved out by hand
        if host.kind(d / "build-facts.json") != "file": raise Problem(f"{d.name} has no build record")
        try: facts = json.loads(host.read(d / "build-facts.json")); build = int(facts["build"]); name = facts["version"]
        except Exception: raise Problem(f"{d.name} has a damaged build record")
        if facts.get("identifier") != IDENTIFIER or RELEASE_NAME.fullmatch(n).group(1) != name or not re.fullmatch(r"[0-9a-f]{64}", str(facts.get("executable_sha256"))) or not re.fullmatch(r"[0-9a-f]{40}", str(facts.get("cdhash"))): raise Problem(f"{d.name} has a damaged build record")
        found.append(Candidate(d / "Glide.app", build, name, facts))
    if not found: raise Problem("There is no new build waiting in Releases.")
    top = max(c.build for c in found); best = [c for c in found if c.build == top]
    if len(best) != 1: raise Problem("more than one build has the highest number: " + ", ".join(c.app.parent.name for c in best))
    verify(host, best[0].app, best[0], rule)
    return best[0]


def unfinished(host):
    """Earlier runs that never reported an end. They are described, never cleaned up."""
    if host.kind(RECOVERY) == "missing": return []
    if host.kind(RECOVERY) != "folder" or host.real(RECOVERY) != RECOVERY: raise Problem("Recovery isn’t an ordinary folder")
    return [RECOVERY / n for n in host.names(RECOVERY) if host.kind(RECOVERY / n) == "folder" and host.kind(RECOVERY / n / "FINISHED.txt") == "missing"]


def where(host, run):
    """What is where right now, in words."""
    out = []
    for p, text in ((INSTALLED, "in Applications"), (run / "previous" / "Glide.app", "the version you had"), (run / "new" / "Glide.app", "the new version, not installed"), (run / "failed" / "Glide.app", "the new version, taken back out")):
        if host.kind(p) != "missing":
            try: v = " (Glide {1}, build {0})".format(*about(host, p))
            except Exception: v = ""
            out.append(f"  {p}: {text}{v}")
    return "\n".join(out) or "  nothing was found"


def quit_glide(host):
    """Asks the one installed copy to quit. Never forced, and only the exact program that was checked is asked."""
    mine = str(INSTALLED / PROGRAM); seen = host.processes()
    other = [p for p in seen if p.path != mine or p.uid != host.user()]
    if other: raise Problem(f"Another copy of Glide is open: {other[0].path}\nQuit it from its menu bar icon, then run this again.")
    if len(seen) > 1: raise Problem("Glide is open more than once. Quit it from its menu bar icon, then run this again.")
    if not seen: return
    p = seen[0]
    if host.process(p.pid) != p: raise Problem("Glide changed while it was being checked. Run this again.")
    host.ask_to_quit(p.pid)
    for _ in range(100):
        now = host.processes()
        if not now: return
        if now != [p]: raise Problem("Another copy of Glide opened during the update. Quit it, then run this again.")
        host.sleep(0.1)
    raise Problem("Glide didn’t quit within 10 seconds. Quit it from its menu bar icon, then run this again.")


GUIDE = """Glide update in progress. If this folder has no FINISHED.txt, the update was interrupted.
Don't delete anything until you know which copy works. Glide must be closed.

  previous/Glide.app   the version you had
  new/Glide.app        the new version, not installed yet
  failed/Glide.app     the new version, taken back out because a check failed

Look in Applications first.
  Glide.app is there and opens: nothing is lost.
  Glide.app is missing: drag previous/Glide.app to Applications.
  You want the old version back: move Applications/Glide.app somewhere else, then drag previous/Glide.app to Applications.
After changing versions macOS may want the permission again. Quit Glide before you change it.
Your settings and layouts are not in here. They were never touched.
"""


def swap(host, new, rule):
    """Every rename is within one disk, so the app is always whole and in exactly one place."""
    had = host.kind(INSTALLED) != "missing"
    before = (about(host, INSTALLED), print_of(host, INSTALLED)) if had else None
    if had: plain(host, INSTALLED); host.satisfies(INSTALLED, None)      # an app that can't be verified can't be promised back
    if host.kind(RECOVERY) == "missing": host.folder(RECOVERY)
    run = RECOVERY / host.stamp()
    if host.kind(run) != "missing": raise Problem(f"{run} exists already. Run this again.")
    if host.volume(RECOVERY) != host.volume(INSTALLED.parent): raise Problem("Recovery and Applications are on different disks, so a safe swap isn’t possible")
    host.folder(run); mine = host.mark(run); staged, previous, failed = run / "new" / "Glide.app", run / "previous" / "Glide.app", run / "failed" / "Glide.app"

    def clean_up():
        """Only what this run made, and only while the previous version isn't in there."""
        if host.kind(run) == "folder" and host.mark(run) == mine and host.kind(previous) == "missing": host.remove(run)

    try:
        host.write(run / "READ ME.txt", GUIDE)
        for d in ("new", "previous", "failed"): host.folder(run / d)
        host.copy(new.app, staged); verify(host, staged, new, rule); inode = host.mark(staged)
        quit_glide(host)
        if (host.kind(INSTALLED) != "missing") != had or had and (about(host, INSTALLED), print_of(host, INSTALLED)) != before: raise Problem("the installed app changed during the update")
    except BaseException: clean_up(); raise

    def back(why):
        """Undo as far as is certain. If anything is unclear, stop and say where every copy is."""
        try:
            if host.kind(INSTALLED) != "missing":
                if host.mark(INSTALLED) != inode: raise Problem("something else is in Applications now")
                host.rename(INSTALLED, failed)
            if had:
                if host.kind(INSTALLED) != "missing": raise Problem("something else is in Applications now")
                host.rename(previous, INSTALLED)
                if (about(host, INSTALLED), print_of(host, INSTALLED)) != before: raise Problem("the restored version doesn’t match")
        except BaseException as e:
            raise Problem(f"{why}\nPutting the old version back failed too: {e}\nNothing was deleted. Open nothing yet. The copies are here:\n{where(host, run)}\nRead {run / 'READ ME.txt'}.") from None
        host.write(run / "FINISHED.txt", "The update failed and was undone.\n")
        raise Problem(f"{why}\n" + (f"Glide {before[0][1]} is back in Applications." if had else "Applications is as it was, without Glide.") + f"\nThe new version is kept in {run}.") from None

    moved = False
    try:
        if had:
            if host.kind(previous) != "missing": raise Problem("the recovery place is taken")
            host.rename(INSTALLED, previous); moved = True
        if host.kind(INSTALLED) != "missing": raise Problem("something appeared in Applications")
        host.rename(staged, INSTALLED); moved = True
        verify(host, INSTALLED, new, rule)
    except BaseException as e:
        # A rename may have happened even though it reported an error, so look instead of trusting the flag.
        if not moved and host.kind(previous) == "missing" and host.kind(staged) != "missing": clean_up(); raise
        back(f"The new version couldn’t be put in place: {e}")
    host.write(run / "FINISHED.txt", "The new version was installed and verified. Keep previous/Glide.app until you know the new one works.\n")
    return previous if had else None


def main(argv, host=None):
    host = host or Host()
    if argv not in ([], ["--check"]): raise Problem(__doc__)
    rule = requirement(pin(host)); left = unfinished(host)
    if left: raise Problem(f"An earlier update didn’t finish. Nothing in it was touched:\n{where(host, left[0])}\nRead {left[0] / 'READ ME.txt'} first. When Glide works again, move that folder out of Recovery and run this again.")
    new = newest(host, rule); have = about(host, INSTALLED) if host.kind(INSTALLED) != "missing" else None
    if have and have[0] >= new.build: print(f"Glide {have[1]} (build {have[0]}) is up to date."); return
    print(f"Glide {f'{have[1]} (build {have[0]})' if have else 'not installed'} → {new.name} (build {new.build})")
    if have:
        try: host.satisfies(INSTALLED, rule); print("Both versions carry the same certificate. Whether macOS keeps the permission isn’t confirmed yet.")
        except Problem: print("The installed version isn’t signed with your certificate, so expect to give the permission again.")
    if argv: print("Nothing was changed."); return
    kept = swap(host, new, rule)
    print(f"Glide {new.name} is installed and closed.")
    print("\nNext:\n  1. Open Glide from Applications.\n  2. If it asks for permission: quit Glide first. Then remove it from the list in System Settings, add it again, and open it.")
    if kept: print(f"\nThe version you had is kept here:\n  {kept}\nTo go back: quit Glide, move the new one out of Applications, and drag that one in. Keep it until you know the new one works.")


if __name__ == "__main__":
    try: main(sys.argv[1:])
    except (Problem, OSError, subprocess.TimeoutExpired) as e: print(f"Not updated. {e}", file=sys.stderr); sys.exit(1)
