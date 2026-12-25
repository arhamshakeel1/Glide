#!/usr/bin/python3 -I
"""Offline checks for update.py. The disk, the signer and the running programs are pretend, in memory only.

It starts itself in a sandbox that refuses writing, starting programs, signals to others and the network, and first
proves that. The real updater object is never used: every one of its methods is replaced with a refusal.
"""
import contextlib, importlib.util, io, json, os, plistlib, subprocess, sys
from pathlib import Path
HERE = Path(__file__).resolve().parent


def load(name):
    spec = importlib.util.spec_from_file_location(name, HERE / f"{name}.py"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m


def outer():
    gate = load("gate"); gate.check_environment(os.environ); work = gate.private_dir("update"); q = lambda s: json.dumps(str(s)); real = Path(os.path.realpath(sys.executable)); base = Path(os.path.realpath(sys.base_prefix)); nonce = os.urandom(16).hex()
    profile = work / "sandbox.sb"
    profile.write_text("\n".join(["(version 1)", "(deny default)", f"(allow process-exec* (literal {q(real)}) (subpath {q(base)}))",
        f'(allow file-read* (literal "/") (subpath "/usr/lib") (subpath "/usr/share") (subpath "/System/Library") (subpath "/System/Cryptexes") (subpath "/System/Volumes/Preboot/Cryptexes") (subpath "/private/var/db/dyld") (literal "/dev/urandom") (literal "/dev/null") (subpath {q(base)}) (subpath {q(HERE)}))',
        "(allow file-read-metadata)", "(allow sysctl-read)", "(allow signal (target self))"]))
    code, text = gate.supervise([gate.tool("/usr/bin/sandbox-exec"), "-f", profile, real, "-I", "-B", HERE / "update_test.py", "--run", nonce], wall=60, cpu=60)
    print(text, end=""); lines = text.splitlines()
    if code != 0 or f"sandbox {nonce}: write, launch and signal refused" not in lines or not lines[-1].startswith(f"UPDATE-RESULT {nonce} ") or not lines[-1].endswith(" failed=0"): print(f"UPDATE CHECKS STOPPED  exit {code}", file=sys.stderr); sys.exit(1)
    print("UPDATE CHECKS PASSED")


def prove_sandbox(nonce):
    refused = 0
    try: open(HERE / "sandbox-probe", "x").close()
    except PermissionError: refused += 1
    try: subprocess.run(["/usr/bin/true"])
    except PermissionError: refused += 1
    try: os.kill(os.getppid(), 0)
    except PermissionError: refused += 1
    if refused != 3: print(f"sandbox {nonce}: NOT ACTIVE ({refused} of 3)"); sys.exit(70)
    print(f"sandbox {nonce}: write, launch and signal refused")


GOOD, OTHER = "A" * 40, "B" * 40


def inner(nonce):
    prove_sandbox(nonce); u = load("update"); build_app = load("build_app")
    for n in [n for n in vars(u.Host) if not n.startswith("__")]: setattr(u.Host, n, lambda *a, _n=n, **k: (_ for _ in ()).throw(AssertionError(f"the real {_n} was reached")))
    passed, failed = [0], []
    def check(n, ok, note=""):
        if ok: passed[0] += 1
        else: failed.append(f"{n} {note}")
    A, REL, REC, P = u.INSTALLED, u.RELEASES, u.RECOVERY, u.Process

    class Fake:
        """A tree of dicts, bytes and links. Apps carry a signer and an identity."""
        def __init__(s):
            s.root = {}; s.log = []; s.faults = {}; s.count = {}; s.ids = {}; s.next = 100; s.procs = []; s.quits = True; s.asked = []; s.hook = {}; s.signer = {}
            s.mkdirs(A.parent); s.mkdirs(REL); s.mkdirs(u.PIN.parent); s.put(u.PIN, f"# note\n{GOOD}\n".encode())
        def step(s, name, *a):
            s.count[name] = s.count.get(name, 0) + 1; key = (name, s.count[name])
            if key in s.hook: s.hook[key]()
            if key in s.faults: raise s.faults[key]
        def change(s, name, *a): s.log.append((name, *map(str, a))); s.step(name)
        def at(s, p):
            d = s.root
            for x in Path(p).parts[1:]:
                if not isinstance(d, dict) or x not in d: return None
                d = d[x]
            return d
        def mkdirs(s, p):
            d = s.root
            for x in Path(p).parts[1:]: d = d.setdefault(x, {})
            return d
        def put(s, p, v): s.mkdirs(Path(p).parent)[Path(p).name] = v
        def app(s, p, version, build, signer=GOOD, code=None, ident=u.IDENTIFIER):
            c = {"Info.plist": plistlib.dumps({"CFBundleIdentifier": ident, "CFBundleVersion": str(build), "CFBundleShortVersionString": version}), "MacOS": {"Glide": (code or f"code {build} {signer}").encode()}, "SIGNER": signer.encode()}
            s.put(p, {"Contents": c}); return s.at(p)
        def release(s, version, build, signer=GOOD, tail="0" * 9, over={}):
            d = REL / f"Glide-{version}-{tail}"; s.app(d / "Glide.app", version, build, signer); h, c = u.print_of(s, d / "Glide.app")
            s.put(d / "build-facts.json", json.dumps({**{"version": version, "build": str(build), "identifier": u.IDENTIFIER, "executable_sha256": h, "cdhash": c}, **over}).encode()); return d
        def kind(s, p):
            v = s.at(p); return "missing" if v is None else "folder" if isinstance(v, dict) else "file" if isinstance(v, bytes) else "link"
        def mark(s, p):
            v = s.at(p)
            if v is None: raise FileNotFoundError(p)
            return s.ids.setdefault(id(v), len(s.ids))
        def volume(s, p): return 1
        def real(s, p): return Path(p) if s.kind(p) != "link" else Path("/elsewhere")
        def names(s, p): return sorted(s.at(p))
        def read(s, p):
            v = s.at(p)
            if not isinstance(v, bytes): raise FileNotFoundError(p)
            return v
        def folder(s, p): s.change("folder", p); s.put(p, {})
        def write(s, p, t): s.change("write", p); s.put(p, t.encode())
        def copy(s, a, b): s.change("copy", a, b); s.put(b, s.clone(s.at(a)))
        def clone(s, v): return {k: s.clone(x) for k, x in v.items()} if isinstance(v, dict) else v
        def rename(s, a, b):
            s.change("rename", a, b)
            if s.at(b) is not None: raise OSError("the destination exists")
            v = s.mkdirs(Path(a).parent).pop(Path(a).name); s.mkdirs(Path(b).parent)[Path(b).name] = v
        def remove(s, p): s.change("remove", p); del s.mkdirs(Path(p).parent)[Path(p).name]
        def satisfies(s, app, rule):
            s.step("satisfies"); who = s.read(app / "Contents/SIGNER").decode()
            if "BROKEN" in who: raise u.Problem("the signature is broken")
            if rule is not None and (rule != u.requirement(GOOD) or who != GOOD): raise u.Problem("it isn’t signed with your certificate")
        def cdhash(s, app): return __import__("hashlib").sha1(s.read(app / u.PROGRAM) + s.read(app / "Contents/SIGNER")).hexdigest()
        def processes(s): s.step("processes"); return list(s.procs)
        def process(s, pid): s.step("process"); return next((p for p in s.procs if p.pid == pid), None)
        def ask_to_quit(s, pid):
            s.asked.append(pid); s.log.append(("quit", pid))
            if s.quits: s.procs = [p for p in s.procs if p.pid != pid]
        def user(s): return 501
        def sleep(s, t): s.step("sleep")
        def stamp(s): return "20261225-150000"
        def app_of(s, p): return u.about(s, p) if s.kind(p) != "missing" else None

    MINE = P(77, 501, "Thu Dec 25 13:08:01 2026", str(A / u.PROGRAM)); RUN = REC / "20261225-150000"
    def world(old=("1.0.3", 5, GOOD), open_=True):
        f = Fake(); f.release("1.0.4", 6)
        if old: f.app(A, *old)
        if old and open_: f.procs = [MINE]
        return f
    def go(f, *a):
        o = io.StringIO(); err = None
        with contextlib.redirect_stdout(o):
            try: u.main(list(a), f)
            except (u.Problem, OSError) as e: err = str(e)
        return o.getvalue(), err
    mutations = lambda f: [l for l in f.log if l[0] in ("folder", "write", "copy", "rename", "remove", "quit")]
    OLD, NEW = (5, "1.0.3"), (6, "1.0.4")

    # R06, R02: a good run
    f = world(); out, err = go(f); check("R06 installs", err is None and f.app_of(A) == NEW and f.asked == [77], err); check("R06 keeps the old one and says where", f.app_of(RUN / "previous/Glide.app") == OLD and str(RUN / "previous/Glide.app") in out); check("R06 leaves Glide closed, deletes nothing", "closed" in out and not any(l[0] == "remove" for l in f.log))
    check("R06 finished", f.kind(RUN / "FINISHED.txt") == "file" and f.kind(RUN / "new/Glide.app") == "missing"); check("R06 again: up to date", "up to date" in go(f)[0]); check("R02 no promise for the same certificate", "isn’t confirmed" in out and "will keep" not in out)
    order = [l[0] for l in f.log]; check("the copy is checked before quitting", order.index("copy") < order.index("quit") < order.index("rename"))
    for who in ("adhoc", OTHER): f = world(("1.0.2", 3, who)); out, err = go(f); check(f"R02 old signer {who[:5]}", err is None and "expect to give the permission again" in out and f.app_of(RUN / "previous/Glide.app") == (3, "1.0.2"), err)
    f = world(None); out, err = go(f); check("first install", err is None and f.app_of(A) == NEW and "kept here" not in out, err)
    f = world(("1.0.3", 5, "BROKEN")); out, err = go(f); check("an old app that can't be verified stops it", err and not mutations(f) and f.app_of(A) == OLD)

    # R01, R07: refused before anything changes
    def refuse(n, change, *a):
        f = world(); change(f); before = json.dumps(f.clone(f.root), default=lambda b: b.hex() if isinstance(b, bytes) else "link", sort_keys=True); out, err = go(f, *a); after = json.dumps(f.clone(f.root), default=lambda b: b.hex() if isinstance(b, bytes) else "link", sort_keys=True)
        check(f"{n}: refused, nothing changed", err is not None and before == after and not mutations(f), f"{err} {mutations(f)}")
    T = REL / "Glide-1.0.4-000000000"
    def replace(signer): return lambda f: f.release("1.0.4", 6, signer)
    refuse("R01 no pin", lambda f: f.mkdirs(u.PIN.parent).pop(u.PIN.name)); refuse("R01 damaged pin", lambda f: f.put(u.PIN, b"hello")); refuse("R01 two pins", lambda f: f.put(u.PIN, f"{GOOD}\n{OTHER}".encode())); refuse("R01 lower case pin", lambda f: f.put(u.PIN, GOOD.lower().encode())); refuse("R01 pin is a link", lambda f: f.put(u.PIN, 1))
    refuse("R01 ad hoc build with a matching record", replace("adhoc")); refuse("R01 another signer with a matching record", replace(OTHER)); refuse("R01 broken signature", replace("BROKEN"))
    refuse("R07 changed program", lambda f: f.put(T / "Glide.app" / u.PROGRAM, b"x")); refuse("R07 no record", lambda f: f.at(T).pop("build-facts.json")); refuse("R07 damaged record", lambda f: f.put(T / "build-facts.json", b"{")); refuse("R07 record of another version", lambda f: f.release("1.0.4", 6, over={"version": "1.0.5"})); refuse("R07 build number differs", lambda f: f.release("1.0.4", 6, over={"build": "9"}))
    refuse("R07 two builds with one number", lambda f: f.release("1.0.4", 6, tail="1" * 9)); refuse("R07 stray folder", lambda f: f.put(REL / "Other", {})); refuse("R07 a link as a release", lambda f: f.put(REL / "Glide-1.0.9-999999999", 1)); refuse("R07 a link as the app", lambda f: f.put(T / "Glide.app", 1)); refuse("R07 a link inside the app", lambda f: f.put(T / "Glide.app/Contents/x", 1)); refuse("R07 another app", lambda f: f.app(T / "Glide.app", "1.0.4", 6, ident="other"))
    refuse("R07 Releases is a link", lambda f: f.put(REL, 1)); refuse("installed app is a link", lambda f: f.put(A, 1)); refuse("installed app isn't Glide", lambda f: f.app(A, "1.0.3", 5, ident="other"))
    refuse("no fall back to an older build", lambda f: (f.release("1.0.3", 5, tail="5" * 9), f.app(A, "1.0.2", 3), f.release("1.0.4", 6, OTHER)))
    f = world(); out, err = go(f, "--check"); check("R07 --check changes nothing", err is None and not mutations(f) and "Nothing was changed" in out and "will keep" not in out); refuse("unknown option", lambda f: None, "--force"); f = world(); f.app(A, "1.0.5", 7); check("no downgrade", "up to date" in go(f)[0] and not mutations(f))

    # R03: running programs
    def held(n, change, asked=()):
        f = world(); change(f); out, err = go(f); check(f"R03 {n}", err is not None and f.app_of(A) == OLD and f.asked == list(asked) and f.kind(RUN) == "missing", f"{err} {f.asked}")
    def later(name, k, act): return lambda f: f.hook.__setitem__((name, k), lambda: act(f))
    held("another copy", lambda f: f.procs.append(P(9, 501, "x", "/tmp/Glide.app/" + u.PROGRAM))); held("another user's copy", lambda f: f.procs.__setitem__(0, MINE._replace(uid=502))); held("open twice", lambda f: f.procs.append(MINE._replace(pid=78)))
    held("the number was reused by another program", later("process", 1, lambda f: f.procs.__setitem__(0, P(77, 501, "later", "/bin/other")))); held("Glide restarted between the checks", later("process", 1, lambda f: f.procs.__setitem__(0, MINE._replace(pid=80)))); held("same number, newer start", later("process", 1, lambda f: f.procs.__setitem__(0, MINE._replace(started="later"))))
    held("never quits, never forced", lambda f: setattr(f, "quits", False), [77]); held("another copy opens while waiting", later("processes", 2, lambda f: f.procs.append(MINE._replace(pid=99))), [77])
    f = world(); f.hook[("processes", 2)] = lambda: f.put(A / u.PROGRAM, b"changed"); out, err = go(f); check("the installed app changed while waiting: left as it is", err and f.read(A / u.PROGRAM) == b"changed" and f.kind(RUN) == "missing" and not any(l[0] == "rename" for l in f.log), err)

    # R04, R05: a fault at every step
    def whole(f): return f.app_of(A) == OLD and f.read(A / u.PROGRAM) == f"code 5 {GOOD}".encode()
    for step, most in (("folder", 5), ("write", 1), ("copy", 1)):
        for k in range(1, most + 1): f = world(); f.faults[(step, k)] = OSError("disk trouble"); out, err = go(f); check(f"R04 {step} {k} fails: the old app stays, Glide keeps running", err and whole(f) and not f.asked and f.kind(RUN) == "missing", err)
    total = world(); go(total); n = total.count["satisfies"]
    for k in range(1, n + 1):
        f = world(); f.faults[("satisfies", k)] = u.Problem("bad signature"); out, err = go(f); ok = whole(f) if err else f.app_of(A) == NEW
        check(f"R04 check {k} of {n} fails", ok, err)
    f = world(); f.faults[("rename", 1)] = OSError("not allowed"); out, err = go(f); check("R04 the old app can't be moved", err and whole(f) and f.kind(RUN) == "missing", err)
    f = world(); f.faults[("rename", 2)] = OSError("not allowed"); out, err = go(f); check("R04 the new app can't be moved in", err and whole(f) and "back in Applications" in err and f.app_of(RUN / "new/Glide.app") == NEW, err); f.stamp = lambda: "20261225-160000"; check("R04 which counts as finished, so a second try works", go(f)[1] is None and f.app_of(A) == NEW)
    f = world(); f.hook[("rename", 2)] = lambda: setattr(f, "count", {**f.count, "satisfies": -99}); f.faults[("satisfies", -98)] = u.Problem("bad after the move"); out, err = go(f); check("R04 the last check fails", err and whole(f) and f.app_of(RUN / "failed/Glide.app") == NEW and f.kind(RUN / "previous/Glide.app") == "missing", err)
    f = world(None); f.hook[("rename", 1)] = lambda: setattr(f, "count", {**f.count, "satisfies": -99}); f.faults[("satisfies", -98)] = u.Problem("bad"); out, err = go(f); check("R04 first install fails: nothing left behind in Applications", err and f.kind(A) == "missing" and "without Glide" in err, err)
    f = world(); f.faults[("rename", 2)] = OSError("a"); f.faults[("rename", 3)] = OSError("b"); out, err = go(f); prev, new = RUN / "previous/Glide.app", RUN / "new/Glide.app"
    check("R05 undo fails too: both copies kept and named", err and f.app_of(prev) == OLD and f.app_of(new) == NEW and str(prev) in err and str(new) in err and "(rename)" not in err and not any(l[0] == "remove" for l in f.log), err)
    before = len(mutations(f)); out, err = go(f); check("R05 the next run explains and touches nothing", err and str(prev) in err and len(mutations(f)) == before); out, err = go(f, "--check"); check("R05 --check too", err and str(prev) in err and len(mutations(f)) == before)
    f = world(); f.hook[("rename", 2)] = lambda: f.put(A, {"mine": b"someone else's"}); out, err = go(f); check("R05 something unrelated appears: not overwritten", err and f.at(A) == {"mine": b"someone else's"} and f.app_of(prev) == OLD and str(prev) in err, err)
    f = world(); f.put(REC / "20261225-120000", {"previous": {"Glide.app": {}}}); out, err = go(f); check("R05 an interrupted run is left alone", err and not mutations(f) and "20261225-120000" in err)
    f = world(); f.put(RUN, {"FINISHED.txt": b"x", "previous": {}}); out, err = go(f); check("a taken recovery name stops it", err and f.kind(RUN / "FINISHED.txt") == "file" and whole(f))
    class Stop(KeyboardInterrupt): pass
    for k in (1, 2):
        f = world(); f.faults[("rename", k)] = Stop()
        try: o, err = go(f)
        except KeyboardInterrupt: err = "stopped"
        check(f"stopped with Control-C at move {k}", err and whole(f), err)

    # R08
    check("R08 the rule is the builder's rule", u.requirement(GOOD) == build_app.requirement(GOOD) and u.IDENTIFIER == build_app.IDENTIFIER and u.PIN == build_app.PIN); src = (HERE / "update.py").read_text()
    check("R03 no way to force, open or trash", not any(w in src for w in ("SIGKILL", "killall", "/usr/bin/open", "/usr/bin/trash", "tccutil", "sudo", "shell=True", "security ")))
    print(f"update checks: {passed[0]} passed, {len(failed)} failed"); [print("FAIL", x) for x in failed[:30]]; print(f"UPDATE-RESULT {nonce} passed={passed[0]} failed={len(failed)}"); sys.exit(1 if failed else 0)


if __name__ == "__main__":
    if sys.argv[1:] == []: outer()
    elif len(sys.argv) == 3 and sys.argv[1] == "--run": inner(sys.argv[2])
    else: sys.exit(__doc__)
