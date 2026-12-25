#!/usr/bin/python3 -I
"""Fail closed gate for the pure offline checks. See docs/SAFETY.md and docs/FINAL_STATUS.md.

It never starts an app, opens a device or uses the network. Every tool is called directly, without a shell, and every
status and output is judged separately. Anything unexpected is a failure. Before each real run the gate proves on inert
fixtures that every check can fail for its intended reason.
"""
import hashlib, json, os, re, resource, signal, stat, struct, subprocess, sys, tempfile, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "Scripts" / "gate"
CLT = Path("/Library/Developer/CommandLineTools/usr/bin")
SDK = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
ARCH = "arm64"
WALL, CPU, OUTPUT_LIMIT = 25.0, 20, 400_000

FORBIDDEN = [  # names that must not appear in any pure source, comments included
    r"CGWarp", r"CGAssociate", r"CGDisplayMoveCursor", r"CGDisplay(Hide|Show)Cursor", r"NSCursor", r"SetsCursorInBackground", r"\bCGS[A-Z]\w+", r"\bSLS?[A-Z]\w+\(",
    r"CGEvent", r"CGPostMouse", r"CGSetLocalEvents", r"tapCreate", r"tapEnable", r"EventTapCreate", r"add(Global|Local)Monitor", r"NSHaptic", r"IOHID", r"IOService", r"IORegistry", r"IOKit",
    r"CoreHID", r"GCMouse", r"MTDevice", r"(?<!Open)MultitouchSupport", r"\bdlopen\b", r"\bdlsym\b", r"CFBundleGetFunctionPointer", r"NSClassFromString", r"NSSelectorFromString", r"performSelector",
    r"\bSelector\(", r"objc_msgSend", r"objc_getClass", r"@_silgen_name", r"@_cdecl", r"@_extern", r"unsafeBitCast", r"AXIsProcess", r"AXUIElement", r"AudioObject", r"DisplayServices", r"SMAppService", r"SMLoginItem",
    r"NSPasteboard", r"NSAppleScript", r"NSUserAppleScript", r"NSAppleEvent", r"osascript", r"\bProcess\(", r"NSTask", r"posix_spawn", r"\bpopen\b", r"\bsystem\(", r"\bfork\(", r"\bexecv", r"NSRunningApplication",
    r"NSWorkspace", r"openApplication", r"DistributedNotification", r"UserDefaults", r"URLSession", r"NWConnection", r"CFSocket", r"\bsocket\(", r"TouchBridge", r"ServiceManagement", r"Carbon", r"Suspended/",
]
IMPORT = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:(?:class|struct|enum|func|var|protocol|typealias)\s+)?([A-Za-z_][\w.]*)", re.M)
MARKER = re.compile(r"^GATE-RESULT v1 run=([0-9a-f]{32}) passed=(\d+) failed=(\d+) refusals=(\d+) end$")


class Stop(Exception):
    """A named reason. The self check relies on the exact kind."""
    def __init__(self, kind, detail=""):
        super().__init__(f"{kind}: {detail}"); self.kind = kind


def check_environment(names):
    bad = sorted(n for n in names if n.startswith("GLIDE_LIVE"))
    if bad: raise Stop("environment", "refusing because these are set: " + ", ".join(bad))   # names only, never values


def tool(path):
    p = Path(path)
    if not p.is_file() or not os.access(p, os.X_OK): raise Stop("tool-missing", str(p))
    return str(p)


def run_tool(args, cwd=None, limit=180):
    """Status and output are judged here, once, for every tool."""
    tool(args[0])
    env = {"PATH": "/usr/bin:/bin", "HOME": "/var/empty", "LC_ALL": "C", "TMPDIR": str(cwd or ROOT / ".build")}
    try: r = subprocess.run([str(a) for a in args], cwd=cwd, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=limit)
    except subprocess.TimeoutExpired: raise Stop("tool-timeout", args[0])
    if r.returncode != 0: raise Stop("tool-failed", f"{args[0]} returned {r.returncode}: {r.stderr.decode('utf8', 'replace')[-1500:]}")
    try: return r.stdout.decode("utf8")
    except UnicodeDecodeError: raise Stop("malformed", f"{args[0]} did not return text")


def inspect_output(text, what):
    if not text.strip(): raise Stop("empty", what)
    return text


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def trusted_file(path, root=None):
    root = (root or ROOT).resolve(); p = Path(path)
    if p.is_symlink(): raise Stop("outside", f"{p} is a link")
    if not p.is_file(): raise Stop("source-missing", str(p))
    if root not in p.resolve().parents: raise Stop("outside", str(p))
    return p


def read_source(p):
    try: s = p.read_text("utf8")
    except UnicodeDecodeError: raise Stop("malformed", f"{p} is not text")
    if not s.strip(): raise Stop("empty", str(p))
    return s


def scan(files, forbidden=FORBIDDEN, imports=None):
    """Returns the number of files searched. A match, an unreadable file or an empty set all stop the run."""
    if not files: raise Stop("empty", "no source files to scan")
    for p in files:
        s = read_source(p)
        for rx in forbidden:
            m = re.search(rx, s)
            if m: raise Stop("forbidden-name", f"{p.name}:{s.count(chr(10), 0, m.start()) + 1}: {m.group(0)}")
        if imports is not None:
            extra = set(IMPORT.findall(s)) - set(imports)
            if extra: raise Stop("forbidden-import", f"{p.name}: {sorted(extra)}")
    return len(files)


def module_files(spec):
    """The directory and the reviewed list must agree exactly."""
    folder = ROOT / spec["path"]
    if folder.is_symlink() or not folder.is_dir(): raise Stop("outside", str(folder))
    found = sorted(str(p.relative_to(folder)) for p in folder.rglob("*") if not p.is_dir() and p.name != ".DS_Store")
    if found != sorted(spec["files"]): raise Stop("membership", f"{spec['path']}: {sorted(set(found) ^ set(spec['files']))}")
    return [trusted_file(folder / f) for f in spec["files"]]


def parse_libraries(text, allowed):
    lines = inspect_output(text, "library list").splitlines()
    if not re.fullmatch(r".+:", lines[0]) or len(lines) < 2: raise Stop("malformed", "library list header")
    out = []
    for l in lines[1:]:
        m = re.fullmatch(r"\t(\S.*) \(compatibility version [\d.]+, current version [\d.]+(?:, (?:weak|reexport|upward))?\)", l)
        if not m: raise Stop("malformed", f"library line {l[:80]!r}")
        out.append(m.group(1))
    extra = sorted(set(out) - set(allowed))
    if extra: raise Stop("forbidden-library", ", ".join(extra))
    return out


def parse_symbols(text, allowed):
    lines = inspect_output(text, "import list").splitlines(); out = []
    for l in lines:
        m = re.fullmatch(r"\s*(?:U )?([_$A-Za-z][\w$.@-]*)", l)
        if not m: raise Stop("malformed", f"import line {l[:80]!r}")
        out.append(m.group(1))
    extra = sorted(set(out) - set(allowed))
    if extra: raise Stop("forbidden-symbol", f"{len(extra)} not on the reviewed list: " + " ".join(extra[:400]))
    return out


def macho(data):
    """Independent of otool: one thin 64 bit arm64 executable with well formed load commands. Returns its libraries."""
    if len(data) < 32: raise Stop("bad-binary", "too short")
    magic, cpu, sub, kind, n, size, flags, _ = struct.unpack("<8I", data[:32])
    if magic != 0xFEEDFACF: raise Stop("bad-binary", f"magic {magic:#x}")
    if cpu != 0x0100000C: raise Stop("bad-binary", f"architecture {cpu:#x}")
    if kind != 2: raise Stop("bad-binary", f"file type {kind}")
    at, end, libs, entry = 32, 32 + size, [], 0
    if end > len(data) or not 0 < n < 4000: raise Stop("bad-binary", "load commands")
    for _ in range(n):
        if at + 8 > end: raise Stop("bad-binary", "truncated load command")
        cmd, length = struct.unpack("<2I", data[at:at + 8])
        if length < 8 or at + length > end: raise Stop("bad-binary", "load command size")
        c = cmd & 0x7FFFFFFF
        if c in (0xC, 0x18, 0x1F, 0x23, 0x20):
            off = struct.unpack("<I", data[at + 8:at + 12])[0]; raw = data[at + off:at + length].split(b"\0")[0]
            try: libs.append(raw.decode("utf8"))
            except UnicodeDecodeError: raise Stop("bad-binary", "library name")
        if c in (0x1C, 0x27): raise Stop("bad-binary", "search path or loader environment present")
        if c == 0x28: entry += 1
        at += length
    if at != end or entry != 1 or not libs: raise Stop("bad-binary", "layout")
    return libs


def parse_result(text, nonce, expect_minimum):
    lines = text.splitlines(); marks = [l for l in lines if l.startswith("GATE-RESULT")]
    if len(marks) != 1 or not lines or lines[-1] != marks[0]: raise Stop("no-result", "final marker missing, repeated or not last")
    m = MARKER.fullmatch(marks[0])
    if not m: raise Stop("no-result", "final marker malformed")
    run, passed, failed, refusals = m.group(1), int(m.group(2)), int(m.group(3)), int(m.group(4))
    if run != nonce: raise Stop("no-result", "marker belongs to another run")
    if failed or refusals: raise Stop("tests-failed", f"{failed} failed, {refusals} unexpected refusals")
    if passed < expect_minimum: raise Stop("no-result", f"only {passed} checks ran, expected at least {expect_minimum}")
    return passed


def supervise(args, expected_digest=None, exe=None, wall=WALL, cpu=CPU, cwd="/"):
    """Runs one child of our own and touches no other process."""
    if expected_digest is not None and digest(exe) != expected_digest: raise Stop("binary-changed", str(exe))
    def limits():
        resource.setrlimit(resource.RLIMIT_CPU, (cpu, cpu)); resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with tempfile.TemporaryFile() as out:
        p = subprocess.Popen([str(a) for a in args], cwd=cwd, env={"LC_ALL": "C"}, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT, preexec_fn=limits, start_new_session=True)
        end = time.monotonic() + wall
        while p.poll() is None:
            if time.monotonic() > end or os.fstat(out.fileno()).st_size > OUTPUT_LIMIT:
                late = time.monotonic() > end; p.kill(); p.wait(); raise Stop("hang" if late else "output-limit", args[-1] if args else "")
            time.sleep(0.02)
        out.seek(0); data = out.read()
    try: text = data.decode("utf8")
    except UnicodeDecodeError: raise Stop("malformed", "program output")
    return p.returncode, text


def sandbox_profile(exe):
    q = lambda s: '"' + str(s).replace("\\", "\\\\").replace('"', '\\"') + '"'
    return "\n".join(["(version 1)", "(deny default)",
        f"(allow process-exec* (literal {q(exe)}))",
        f"(allow file-read* (literal \"/\") (literal {q(exe)}) (subpath \"/usr/lib\") (subpath \"/System/Library\") (subpath \"/System/Cryptexes\") (subpath \"/System/Volumes/Preboot/Cryptexes\") (subpath \"/private/var/db/dyld\") (literal \"/dev/urandom\") (literal \"/dev/random\") (literal \"/dev/null\"))",
        "(allow file-read-metadata)", "(allow sysctl-read)", "(allow signal (target self))"])


def private_dir(prefix):
    base = ROOT / ".build" / "gate"; base.mkdir(parents=True, exist_ok=True)
    if base.is_symlink() or ROOT not in base.resolve().parents: raise Stop("outside", str(base))
    d = Path(tempfile.mkdtemp(prefix=prefix + "-", dir=base))
    if stat.S_IMODE(d.stat().st_mode) != 0o700: raise Stop("outside", "directory is not private")
    return d


def prove_gates(work):
    """Inert fixtures only. Nothing dangerous is called, linked or built."""
    f = work / "fixtures"; f.mkdir()
    def expect(kind, name, action):
        try: action()
        except Stop as s:
            if s.kind != kind: raise SystemExit(f"GATE BROKEN: {name} stopped with {s.kind}, expected {kind}")
            return
        raise SystemExit(f"GATE BROKEN: {name} was not caught")
    def text(name, s): p = f / name; p.write_text(s); return p
    lib = "x:\n\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1.0.0)\n"
    n1, n2 = "a" * 32, "b" * 32
    good = f"work\nGATE-RESULT v1 run={n1} passed=9 failed=0 refusals=0 end\n"
    link = f / "link.swift"; link.symlink_to("/etc/hosts")
    changed = text("binary", "one"); before = digest(changed); changed.write_text("two")
    cases = [
        ("forbidden-name", "forbidden name", lambda: scan([text("a.swift", "let x = 1 // CGWarp" + "MouseCursorPosition")])),
        ("forbidden-name", "runtime lookup", lambda: scan([text("b.swift", "let f = dl" + "sym(h, n)")])),
        ("forbidden-import", "forbidden import", lambda: scan([text("c.swift", "import AppKit\n")], imports=["Foundation"])),
        ("empty", "empty scan set", lambda: scan([])),
        ("empty", "empty source", lambda: scan([text("d.swift", " \n")])),
        ("malformed", "source is not text", lambda: ((f / "e.swift").write_bytes(b"\xff\xfe\x00"), scan([f / "e.swift"]))),
        ("outside", "link out of the tree", lambda: trusted_file(link)),
        ("source-missing", "missing source", lambda: trusted_file(f / "none.swift")),
        ("forbidden-library", "forbidden library", lambda: parse_libraries(lib + "\t/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit (compatibility version 1.0.0, current version 1.0.0)\n", ["/usr/lib/libSystem.B.dylib"])),
        ("malformed", "corrupted library list", lambda: parse_libraries(lib + "\t/usr/lib/lib", ["/usr/lib/libSystem.B.dylib"])),
        ("empty", "empty library list", lambda: parse_libraries("", [])),
        ("forbidden-symbol", "forbidden import symbol", lambda: parse_symbols("_malloc\n_CGWarp" + "MouseCursorPosition\n", ["_malloc"])),
        ("malformed", "corrupted import list", lambda: parse_symbols("_malloc\n%%%\n", ["_malloc"])),
        ("empty", "empty import list", lambda: parse_symbols("\n", ["_malloc"])),
        ("tool-missing", "missing tool", lambda: run_tool([f / "no-such-tool"])),
        ("tool-failed", "failing inspector", lambda: run_tool(["/usr/bin/false"])),
        ("empty", "silent inspector", lambda: inspect_output(run_tool(["/usr/bin/true"]), "fixture")),
        ("bad-binary", "truncated binary", lambda: macho(b"\xcf\xfa\xed\xfe")),
        ("bad-binary", "wrong architecture", lambda: macho(struct.pack("<8I", 0xFEEDFACF, 0x01000007, 3, 2, 1, 8, 0, 0) + b"\0" * 8)),
        ("bad-binary", "not a binary", lambda: macho(b"#!/bin/sh\n" + b" " * 64)),
        ("binary-changed", "binary changed after inspection", lambda: supervise(["/usr/bin/true"], before, changed)),
        ("environment", "live variable, even empty", lambda: check_environment({"GLIDE_LIVE_ANYTHING": "", "HOME": "x"})),
        ("no-result", "missing marker", lambda: parse_result("offline: 9 passed, 0 failed\n", n1, 1)),
        ("no-result", "marker not last", lambda: parse_result(good + "more\n", n1, 1)),
        ("no-result", "stale marker", lambda: parse_result(good, n2, 1)),
        ("no-result", "partial summary", lambda: parse_result(f"GATE-RESULT v1 run={n1} passed=9", n1, 1)),
        ("no-result", "too few checks", lambda: parse_result(good, n1, 10)),
        ("tests-failed", "failed test", lambda: parse_result(good.replace("failed=0", "failed=1"), n1, 1)),
        ("tests-failed", "unexpected refusal", lambda: parse_result(good.replace("refusals=0", "refusals=2"), n1, 1)),
        ("hang", "program that hangs", lambda: supervise(["/bin/sleep", "5"], wall=0.3)),
    ]
    for c in cases: expect(*c)
    if parse_result(good, n1, 9) != 9: raise SystemExit("GATE BROKEN: a good result was refused")
    return len(cases)


def allowlist(name):
    lines = [l.split("#")[0].strip() for l in read_source(trusted_file(HERE / name)).splitlines()]
    return [l for l in lines if l]


def compile_program(plan, work):
    out = work / "out"; out.mkdir(); cache = ROOT / ".build" / "gate-cache"; cache.mkdir(exist_ok=True)      # compiled system headers only
    if not (SDK / "SDKSettings.json").is_file(): raise Stop("tool-missing", str(SDK))
    base = [CLT / "swiftc", "-sdk", SDK, "-target", f"{ARCH}-apple-macosx14.0", "-swift-version", "5", "-module-cache-path", cache, "-I", out, "-enable-testing", "-Onone", "-no-stdlib-rpath",
            "-Xfrontend", "-disable-autolink-library", "-Xfrontend", "swiftIOKit"]
    objects, sources, total = [], {}, 0
    for c in plan.get("c", []):
        files = module_files(c); total += scan(files); units = [p for p in files if p.suffix == ".c"]
        for p in files:
            sources[str(p.relative_to(ROOT))] = digest(p)
            extra = set(re.findall(r'#\s*include\s*[<"]([^>"]+)', read_source(p))) - set(c["includes"])
            if extra: raise Stop("forbidden-import", f"{p.name}: {sorted(extra)}")
        for p in units:
            o = out / (p.stem + ".c.o"); run_tool([CLT / "clang", "-isysroot", SDK, "-target", f"{ARCH}-apple-macosx14.0", "-std=c17", "-Wall", "-Wextra", "-Werror", "-I", ROOT / c["path"] / "include", "-c", p, "-o", o], cwd=work); objects.append(o)
        base += ["-I", ROOT / c["path"] / "include"]
    for m in plan["modules"]:
        files = module_files(m); total += scan(files, imports=m["imports"])
        for p in files: sources[str(p.relative_to(ROOT))] = digest(p)
        run_tool(base + ["-parse-as-library", "-module-name", m["name"], "-emit-module", "-emit-module-path", out / f"{m['name']}.swiftmodule", "-wmo", "-c", *files, "-o", out / f"{m['name']}.o"], cwd=work)
        objects.append(out / f"{m['name']}.o")
    mains = module_files(plan["main"]); total += scan(mains, imports=plan["main"]["imports"])
    for p in mains: sources[str(p.relative_to(ROOT))] = digest(p)
    exe = out / "check"
    run_tool(base + ["-module-name", "Check", *mains, *objects, "-o", exe], cwd=work)
    for name, d in sources.items():
        if digest(ROOT / name) != d: raise Stop("binary-changed", f"{name} changed while building")
    return exe, sources, total


def inspect_program(exe, plan):
    d = digest(exe); libs = macho(Path(exe).read_bytes()); allowed = allowlist(plan["libraries"])
    listed = parse_libraries(run_tool([CLT / "otool", "-arch", ARCH, "-L", exe]), allowed)
    if sorted(listed) != sorted(libs): raise Stop("malformed", "two readings of the libraries differ")
    symbols = parse_symbols(run_tool([CLT / "nm", "-arch", ARCH, "-u", exe]), allowlist(plan["symbols"]))
    if digest(exe) != d: raise Stop("binary-changed", str(exe))
    return d, len(libs), len(symbols)


def main(argv):
    names = [a for a in argv if not a.startswith("--")]; inspect_only = "--inspect" in argv
    if set(argv) - set(names) - {"--inspect"}: raise Stop("usage", "unknown option")
    check_environment(os.environ)
    plans = json.loads(read_source(trusted_file(HERE / "programs.json")))
    if not names or set(names) - set(plans): raise Stop("usage", f"choose from {sorted(plans)}")
    sandbox = tool("/usr/bin/sandbox-exec")
    for name in names:
        plan = plans[name]; work = private_dir(name)
        print(f"[{name}] gates proven on {prove_gates(work)} fixtures", flush=True)
        exe, sources, scanned = compile_program(plan, work); d, libs, syms = inspect_program(exe, plan)
        print(f"[{name}] {scanned} sources scanned, {libs} libraries and {syms} imports on the reviewed lists, {ARCH}, sha256 {d[:16]}", flush=True)
        if inspect_only: print(f"[{name}] inspected only, not run"); continue
        profile = work / "sandbox.sb"; profile.write_text(sandbox_profile(exe)); nonce = os.urandom(16).hex()
        code, text = supervise([sandbox, "-f", profile, exe, "--prove-failure", nonce], d, exe)
        if code != 3 or f"negative control {nonce}: caught" not in text: raise Stop("negative-control", f"exit {code}: {text[-300:]}")
        code, text = supervise([sandbox, "-f", profile, exe, "--run", nonce], d, exe)
        body = "\n".join(l for l in text.splitlines() if not l.startswith("GATE-RESULT")); print(body)
        if code != 0: raise Stop("tests-failed", f"exit {code}")
        if f"sandbox {nonce}: write refused" not in text: raise Stop("sandbox", "the program could not confirm its sandbox")
        n = parse_result(text, nonce, plan["minimum"])
        (work / "result.json").write_text(json.dumps({"program": name, "passed": n, "sha256": d, "sources": sources}, indent=1))
        print(f"[{name}] GATE PASSED: {n} checks, negative control caught, sandbox confirmed", flush=True)


if __name__ == "__main__":
    try: main(sys.argv[1:])
    except Stop as s: print(f"GATE STOPPED  {s}", file=sys.stderr); sys.exit(1)
