#!/usr/bin/python3 -I
"""Builds, inspects and archives Glide. Never runs it. Shares the fail closed helpers of Scripts/gate.py.

Usage: build_app.py --inspect    build and list imports for review. Hands over nothing.
       build_app.py --release    needs a clean commit and a passing offline gate in this same run.
       build_app.py --certificate   remember the owner's signing certificate. Reads its public fingerprint only.
Never writes to dist or /Applications, and never overwrites a release.
"""
import concurrent.futures, importlib.util, json, os, plistlib, re, shutil, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("gate", ROOT / "Scripts" / "gate.py"); gate = importlib.util.module_from_spec(spec); spec.loader.exec_module(gate)
Stop, CLT, SDK = gate.Stop, gate.CLT, gate.SDK
VERSION, BUILD, IDENTIFIER = "1.6.3", "15", "app.glide.trackpad"

# Never allowed anywhere. No list below can lift these: nothing may move, hide, lock or restyle the pointer, drive the
# trackpad's motor directly, or run other programs' code.
NEVER = [r"CGWarp", r"CGAssociate", r"CGDisplayMoveCursor", r"CGDisplay(Hide|Show)Cursor", r"\bNSCursor", r"SetsCursorInBackground", r"\bCGS[A-Z]\w+", r"\bSLS?[A-Z]\w+\(", r"CGEventPost", r"CGPostMouse", r"CGSetLocalEvents", r"mouseCursorPosition",
         r"(?i)sensoryFeedback", r"MTActuator", r"MTDeviceSet\w*", r"IOHID", r"IORegistry", r"CoreHID", r"GCMouse", r"\.mouseMoved", r"\.cghidEventTap",
         r"NSUserAppleScript", r"NSTask", r"posix_spawn", r"\bpopen\b", r"(?<![.\w])system\(", r"\bfork\(", r"\bexecv", r"performSelector", r"objc_msgSend", r"objc_getClass", r"@_silgen_name", r"@_cdecl", r"unsafeBitCast",
         r"CFBundleGetFunctionPointer", r"URLSession", r"NWConnection", r"CFSocket", r"Suspended/", r"videoSliderAdded", r"addVideoSlider", r"kAudioHardwarePropertyDefaultOutputDevice\W[^\n]*Set"]
# Approved by the owner on 25 December 2026 (docs/SAFETY.md): touch feedback through Apple's documented manager, in one file
# and in one form. Everywhere else only these words may contain the name, so another feedback interface is still refused.
HAPTIC_FILE, HAPTIC_CALL = "Haptics.swift", "NSHapticFeedbackManager.defaultPerformer.perform("
HAPTIC_WORDS = {"haptic", "haptics", "Haptic", "Haptics", "HapticLevel", "HapticOutput", "setHaptics", "sampleHaptics"}
BRIDGE = ["touchbridge.c", "systembridge.m", "TouchBridge.h"]
# Allowed only in the files that were reviewed for it.
ONLY = {r"\bdlopen\b": BRIDGE, r"\bdlsym\b": BRIDGE, r"(?<!Open)MultitouchSupport": BRIDGE, r"\bMT(Device|Register|Unregister)": ["touchbridge.c"], r"NSClassFromString|NSSelectorFromString|methodForSelector": ["systembridge.m"], r"DisplayServices|CoreBrightness|SACLock|CoreDockSend": ["systembridge.m"],
        r"tapCreate|tapEnable": ["LiveCapture.swift"], r"import IOKit|IOService|IONotification": ["LiveCapture.swift"], r"\.post\(tap": ["Keyboard.swift"], r"\bCGEvent\(": ["Keyboard.swift", "Hardware.swift"], r"CGEventSource": ["Keyboard.swift", "LiveCapture.swift"],
        r"AXUIElement": ["SystemPort.swift"], r"\bProcess\(": ["Hardware.swift"], r"osascript|/usr/bin/|/bin/|Tool\.run": ["SystemPort.swift"], r"AXIsProcess": ["LiveCapture.swift", "Permission.swift", "SystemPort.swift"], r"addGlobalMonitor": ["AppController.swift"], r"addLocalMonitor": ["AppController.swift", "Controls.swift", "PracticeSession.swift"],
        r"NSAppleScript|NSAppleEvent|AEDesc|SBApplication": ["Hardware.swift", "systembridge.m", "SystemPort.swift"], r"NSPasteboard": ["OtherPanes.swift"], r"SMAppService": ["AppModel.swift"], r"AudioObject": ["Hardware.swift"], r"EventHotKey|(?:Install|Remove)EventHandler|EventHandlerRef|GetEvent(?:Dispatcher|Parameter)": [], r"NSEvent\.mouseLocation": ["HUD.swift", "AppController.swift"]}
TOUCH_SYMBOLS = {"MTDeviceCreateList", "MTDeviceStart", "MTDeviceStop", "MTDeviceIsBuiltIn", "MTDeviceGetDeviceID", "MTDeviceGetSensorSurfaceDimensions", "MTDeviceGetFamilyID", "MTRegisterContactFrameCallbackWithRefcon", "MTUnregisterContactFrameCallback"}
# The keyboard light. Exactly these, written out as constants.
RUNTIME = {'@"KeyboardBrightnessClient"', '@"copyKeyboardBacklightIDs"', '@"brightnessForKeyboard:"', '@"setBrightness:forKeyboard:"'}
# The Seek slider, Run Shortcut and Sleep Display. Fixed paths, separate arguments, no shell.
TOOLS = {'"/usr/bin/osascript"', '"/usr/bin/shortcuts"', '"/usr/bin/pmset"'}
PRIVATE = {"/System/Library/PrivateFrameworks/" + p for p in ("MultitouchSupport.framework/MultitouchSupport", "DisplayServices.framework/DisplayServices", "CoreBrightness.framework/CoreBrightness", "login.framework/login")}
# Must not appear as text or names inside the finished program either.
IN_BINARY = [b"CGWarp", b"CGAssociateMouse", b"CGDisplayHideCursor", b"CGDisplayShowCursor", b"CGDisplayMoveCursor", b"SetsCursorInBackground", b"NSCursor", b"MTActuator", b"MTDeviceSet", b"sensoryFeedback", b"IOHID", b"posix_spawn", b"NSURLSession", b"holdCorrection"]


def scan_sources(files):
    """Returns the count. Every file, every rule."""
    if not files: raise Stop("empty", "no sources")
    for p in files:
        s = gate.read_source(p)
        for rx in NEVER:
            m = re.search(rx, s)
            if m: raise Stop("forbidden-name", f"{p.name}:{s.count(chr(10), 0, m.start()) + 1}: {m.group(0)}")
        for rx, names in ONLY.items():
            if p.name not in names and re.search(rx, s): raise Stop("forbidden-name", f"{p.name}: {rx} belongs only in {names}")
        words = set(re.findall(r"\w*haptic\w*", s, re.I)); call = s.count(HAPTIC_CALL) == 1 == s.count("NSHaptic") if p.name == HAPTIC_FILE else "NSHaptic" not in s
        if words - HAPTIC_WORDS - ({"NSHapticFeedbackManager"} if p.name == HAPTIC_FILE else set()) or not call: raise Stop("forbidden-name", f"{p.name}: touch feedback outside its reviewed form")
        if p.name == "touchbridge.c" and set(re.findall(r'"(MT\w+)"', s)) != TOUCH_SYMBOLS: raise Stop("forbidden-name", "the touch bridge may load only its reviewed functions")
        if p.name == "SystemPort.swift" and s.count("pmset") != s.count('Tool.run("/usr/bin/pmset", ["displaysleepnow"], '): raise Stop("forbidden-name", "pmset may only put the display to sleep")
        if p.name == "SystemPort.swift" and set(re.findall(r"Tool\.run\(([^,]*),", s)) - TOOLS: raise Stop("forbidden-name", "only the three reviewed Apple tools may be started")
        if p.name == "systembridge.m" and set(re.findall(r'NS(?:Class|Selector)FromString\((@"[^"]*"|[^)]*)', s)) != RUNTIME: raise Stop("forbidden-name", "the system bridge may look up only its reviewed names")
        if set(re.findall(r"/System/Library/PrivateFrameworks/[\w./]+", s)) - PRIVATE: raise Stop("forbidden-name", f"{p.name}: private framework")
    return len(files)


def check_binary_text(data):
    for b in IN_BINARY:
        if b in data: raise Stop("forbidden-text", b.decode())
    if set(re.findall(rb"NS[A-Za-z]*Haptic[A-Za-z]*", data)) - {b"NSHapticFeedbackManager"}: raise Stop("forbidden-text", "another feedback interface")
    extra = set(m.decode() for m in re.findall(rb"MT(?:Device|Register|Unregister)[A-Za-z]+", data)) - TOUCH_SYMBOLS
    if extra: raise Stop("forbidden-text", str(sorted(extra)))
    private = {m.decode() for m in re.findall(rb"/System/Library/PrivateFrameworks/[\w./]+", data)}
    if private != PRIVATE: raise Stop("forbidden-text", f"private paths {private ^ PRIVATE}")


def prove_scans(work):
    """Text fixtures only. Each planted problem must be caught for its own reason."""
    f = work / "scan-fixtures"; f.mkdir(); n = 0
    def expect(kind, action):
        nonlocal n
        try: action()
        except Stop as s:
            if s.kind == kind: n += 1; return
            raise SystemExit(f"BUILD GATE BROKEN: {s.kind} instead of {kind}")
        raise SystemExit(f"BUILD GATE BROKEN: {kind} not caught")
    def t(name, s): p = f / name; p.write_text(s); return p
    for i, bad in enumerate(["CGWarp" + "MouseCursorPosition(p)", "NSCursor" + ".hide()", "CGEvent." + "tapCreate(x)", "NSHaptic" + "FeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)", "let x = Core" + "HapticsEngine()", "NSEvent.add" + "GlobalMonitorForEvents", "import UIKit; .sensory" + "Feedback(x)", "mask |= .mouse" + "Moved", "let r = sys" + "tem(cmd)"]): expect("forbidden-name", lambda: scan_sources([t(f"n{i}.swift", bad)]))
    expect("forbidden-name", lambda: scan_sources([t("Other.swift", "CGEvent.tap" + "Create(x)")])); hap = HAPTIC_CALL + ".alignment, performanceTime: .now)"; scan_sources([t("Haptics.swift", hap)]); scan_sources([t("Words.swift", 'Text("Haptic Feedback")')])
    for bad in (hap + "; " + hap, "NSHaptic" + "FeedbackManager.other()", hap + "; Private" + "HapticDriver()"): expect("forbidden-name", lambda: scan_sources([t("Haptics.swift", bad)]))
    expect("forbidden-name", lambda: scan_sources([t("Keys.swift", "RegisterEvent" + "HotKey(1, 2)")])); expect("forbidden-name", lambda: scan_sources([t("Stray.swift", "dl" + "sym(a, b)")]))
    expect("forbidden-name", lambda: scan_sources([t("touchbridge.c", '"MTDeviceStart", "MTActuate"')])); expect("forbidden-name", lambda: scan_sources([t("systembridge.m", '"/System/Library/PrivateFrameworks/Other.framework/Other"')])); expect("empty", lambda: scan_sources([]))
    good = "\0".join(sorted(PRIVATE)).encode() + b"\0MTDeviceStart\0"
    for bad in (b"SetsCursor" + b"InBackground", b"MTDeviceSet" + b"Param", b"NSHap" + b"ticEngine", b"/System/Library/PrivateFrameworks/Other.framework/Other"): expect("forbidden-text", lambda: check_binary_text(good + bad + b"\0"))
    expect("forbidden-text", lambda: check_binary_text(b"nothing private")); check_binary_text(good)
    return n


def info():
    with open(ROOT / "Resources" / "Info.plist", "rb") as f: p = plistlib.load(f)
    if (p["CFBundleShortVersionString"], p["CFBundleVersion"], p["CFBundleIdentifier"]) != (VERSION, BUILD, IDENTIFIER): raise Stop("malformed", "Info.plist version")
    return p


def compile_app(plan, work):
    out = work / "out"; out.mkdir(); cache = ROOT / ".build" / "gate-cache"; cache.mkdir(parents=True, exist_ok=True); sources, allfiles, objects = {}, [], []
    target = f"{gate.ARCH}-apple-macosx14.0"; inc = []
    for m in plan["modules"]:
        files = gate.module_files(m); allfiles += files
        for p in files: sources[str(p.relative_to(ROOT))] = gate.digest(p)
        if m["kind"] != "c":
            for p in files:
                extra = set(gate.IMPORT.findall(gate.read_source(p))) - set(m["imports"])
                if extra: raise Stop("forbidden-import", f"{p.name}: {sorted(extra)}")
    count = scan_sources([p for p in allfiles if "Sources/PadCore" not in str(p)]); count += gate.scan([p for p in allfiles if "Sources/PadCore" in str(p)], imports=["Foundation"])
    for m in plan["modules"]:
        folder = ROOT / m["path"]; files = [folder / f for f in m["files"]]
        if m["kind"] == "c":
            inc += ["-I", folder / "include"]
            for p in (p for p in files if p.suffix in (".c", ".m")):
                o = out / (p.stem + ".o"); gate.run_tool([CLT / "clang", "-isysroot", SDK, "-target", target, *(["-fobjc-arc"] if p.suffix == ".m" else ["-std=c17"]), "-O2", "-Wall", "-Wextra", "-Werror", "-fstack-protector-strong", *inc, "-c", p, "-o", o], cwd=work); objects.append(o)
            continue
        base = [CLT / "swiftc", "-sdk", SDK, "-target", target, "-swift-version", "5", "-module-cache-path", cache, "-I", out, *inc, "-O", "-wmo", "-no-stdlib-rpath"]
        if m["kind"] == "module":
            o = out / f"{m['name']}.o"; gate.run_tool(base + ["-parse-as-library", "-module-name", m["name"], "-emit-module", "-emit-module-path", out / f"{m['name']}.swiftmodule", "-c", *files, "-o", o], cwd=work); objects.append(o)
        else:
            exe = out / "Glide"; frameworks = [x for f in plan["frameworks"] for x in ("-framework", f)]
            gate.run_tool(base + ["-module-name", "Glide", *files, *objects, *frameworks, "-Xlinker", "-dead_strip", "-Xlinker", "-x", "-o", exe], cwd=work)
    for name, d in sources.items():
        if gate.digest(ROOT / name) != d: raise Stop("binary-changed", name)
    return exe, sources, count


def names(text):
    out = []
    for l in gate.inspect_output(text, "import list").splitlines():
        m = re.fullmatch(r"\s*(?:U )?([_$A-Za-z][\w$.@-]*)", l)
        if not m: raise Stop("malformed", l[:80])
        out.append(m.group(1))
    return out


CERTIFICATE, PIN = "Glide Local Signing", ROOT / "Scripts" / "gate" / "signing.txt"


def pinned():
    """The certificate every build must use, or None before there is one. Never falls back once it is set."""
    if not PIN.exists(): return None
    lines = gate.allowlist("signing.txt")
    if len(lines) != 1 or not re.fullmatch(r"[0-9A-F]{40}", lines[0]): raise Stop("malformed", "signing.txt")
    return lines[0]


def remember_certificate():
    r = subprocess.run(["/usr/bin/security", "find-identity", "-p", "codesigning"], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=30)
    found = set(re.findall(r'\) ([0-9A-F]{40}) "' + re.escape(CERTIFICATE) + '"', r.stdout))
    if len(found) != 1: raise Stop("usage", f"expected one certificate named {CERTIFICATE}, found {len(found)}")
    new = found.pop()
    if pinned() not in (None, new): raise Stop("usage", "a different certificate is already in use. Changing it means granting the permission again.")
    PIN.write_text(f"# Public fingerprint of the owner's certificate. The private key stays in their keychain.\n{new}\n"); print(f"Builds will be signed with {CERTIFICATE}.")


def requirement(pin): return f'identifier "{IDENTIFIER}" and certificate leaf = H"{pin.lower()}"'


def sign(app):
    pin = pinned(); who = ["--sign", pin, "-r=designated => " + requirement(pin)] if pin else ["--sign", "-"]
    # The keychain is found through the real home folder. macOS may ask the owner to allow the key.
    try: r = subprocess.run(["/usr/bin/codesign", "--force", *who, "--timestamp=none", "--identifier", IDENTIFIER, str(app)], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=170)
    except subprocess.TimeoutExpired: raise Stop("tool-timeout", "macOS is waiting for the owner to allow the signing key. Nothing was released")
    if r.returncode: raise Stop("tool-failed", r.stderr[-300:])


def bundle(exe, where, work):
    app = where / "Glide.app"; c = app / "Contents"; (c / "MacOS").mkdir(parents=True); (c / "Resources").mkdir()
    (c / "MacOS" / "Glide").write_bytes(exe.read_bytes()); (c / "MacOS" / "Glide").chmod(0o755); (c / "PkgInfo").write_bytes(b"APPL????")
    with open(c / "Info.plist", "wb") as f: plistlib.dump(info(), f)
    (c / "Resources" / "NOTICES.md").write_text(gate.read_source(ROOT / "NOTICES.md"))
    (c / "Resources" / "AppIcon.icns").write_bytes((ROOT / "Resources" / "AppIcon.icns").read_bytes()); (c / "Resources" / "en.lproj").mkdir()
    (c / "Resources" / "en.lproj" / "Localizable.strings").write_bytes((ROOT / "Resources" / "en.lproj" / "Localizable.strings").read_bytes())
    sign(app)
    return app


EXPECTED = {"Contents/Info.plist", "Contents/PkgInfo", "Contents/MacOS/Glide", "Contents/Resources/AppIcon.icns", "Contents/Resources/NOTICES.md", "Contents/Resources/en.lproj/Localizable.strings", "Contents/_CodeSignature/CodeResources"}


def contents(app):
    found = {}
    for p in sorted(Path(app).rglob("*")):
        if p.is_symlink(): raise Stop("outside", f"{p} is a link")
        if p.is_dir(): continue
        found[str(p.relative_to(app))] = (gate.digest(p), oct(p.stat().st_mode & 0o777))
    if set(found) != EXPECTED: raise Stop("membership", str(sorted(set(found) ^ EXPECTED)))
    return found


def signed(app):
    """codesign reports on stderr, so status and text are judged here."""
    def run(*a):
        r = subprocess.run(["/usr/bin/codesign", *a, str(app)], capture_output=True, stdin=subprocess.DEVNULL, timeout=60)
        if r.returncode != 0: raise Stop("tool-failed", r.stderr.decode()[-300:])
        return (r.stdout + r.stderr).decode()
    run("--verify", "--strict", "--deep"); d = run("-dvvvv")
    pin = pinned()
    if pin and (f"Authority={CERTIFICATE}\n" not in d or f"designated => {requirement(pin)}" not in run("-d", "-r-")): raise Stop("malformed", "not signed with the remembered certificate")
    if ("Signature=adhoc" in d) == bool(pin) or f"Identifier={IDENTIFIER}\n" not in d or "arm64" not in d: raise Stop("malformed", "signature details")
    if "<key>" in run("-d", "--entitlements", "-", "--xml"): raise Stop("membership", "unexpected entitlements")
    m = re.search(r"^CDHash=([0-9a-f]{40})$", d, re.M)
    if not m: raise Stop("malformed", "no code hash")
    return m.group(1)


def inspect_bundle(app, plan):
    exe = app / "Contents" / "MacOS" / "Glide"; data = exe.read_bytes(); libs = gate.macho(data); check_binary_text(data)
    listed = gate.parse_libraries(gate.run_tool([CLT / "otool", "-arch", gate.ARCH, "-L", exe]), gate.allowlist(plan["libraries"]))
    if sorted(listed) != sorted(libs): raise Stop("malformed", "two readings of the libraries differ")
    imports = gate.parse_symbols(gate.run_tool([CLT / "nm", "-arch", gate.ARCH, "-u", exe]), gate.allowlist(plan["symbols"]))
    if gate.run_tool(["/usr/bin/lipo", "-archs", exe]).split() != [gate.ARCH]: raise Stop("bad-binary", "architectures")
    with open(app / "Contents" / "Info.plist", "rb") as f: p = plistlib.load(f)
    if p != info(): raise Stop("malformed", "Info.plist")
    gate.run_tool(["/usr/bin/plutil", "-lint", app / "Contents" / "Info.plist"])
    return len(libs), len(imports)


def main(argv):
    if argv == ["--certificate"]: return remember_certificate()
    if argv not in (["--inspect"], ["--release"]): raise Stop("usage", __doc__)
    gate.check_environment(os.environ); plan = json.loads(gate.read_source(gate.trusted_file(ROOT / "Scripts" / "gate" / "app.json"))); work = gate.private_dir("app")
    print(f"scans proven on {prove_scans(work)} fixtures", flush=True)
    git = lambda *a: gate.run_tool(["/usr/bin/git", "-C", ROOT, *a]).strip()
    if argv == ["--release"]:
        if git("status", "--porcelain"): raise Stop("usage", "commit everything first")
    # The checks and the compile don't depend on each other, so they run side by side. Both must succeed.
    with concurrent.futures.ThreadPoolExecutor(1) as pool:
        tests = pool.submit(gate.supervise, ["/usr/bin/python3", "-I", ROOT / "Scripts" / "gate.py", "glide"], wall=170, cpu=170, cwd=str(ROOT)) if argv == ["--release"] else None
        exe, sources, count = compile_app(plan, work); d = gate.digest(exe)
        if tests:
            code, text = tests.result(); print(text, end="", flush=True)
            if code != 0 or "[glide] GATE PASSED" not in text: raise Stop("tests-failed", "glide")
            tested = text
    print(f"{count} sources scanned and compiled, sha256 {d[:16]}", flush=True)
    if argv == ["--inspect"]:
        data = exe.read_bytes(); libs = gate.macho(data); check_binary_text(data); syms = names(gate.run_tool([CLT / "nm", "-arch", gate.ARCH, "-u", exe]))
        (work / "imports.txt").write_text("\n".join(sorted(set(syms))) + "\n"); (work / "libraries.txt").write_text("\n".join(libs) + "\n"); print(f"for review: {work.relative_to(ROOT)}/imports.txt ({len(set(syms))}) and libraries.txt ({len(libs)})"); return
    commit = git("rev-parse", "--short=9", "HEAD"); base = ROOT / "Releases"; base.mkdir(exist_ok=True); rel = base / f"Glide-{VERSION}-{commit}"
    if rel.exists(): raise Stop("usage", f"{rel.name} exists already and is never overwritten")
    stage = work / "stage"; stage.mkdir(); app = bundle(exe, stage, work); libs, imports = inspect_bundle(app, plan); first = contents(app); cd = signed(app)
    rel.mkdir(); gate.run_tool(["/usr/bin/ditto", app, rel / "Glide.app"]); gate.run_tool(["/usr/bin/ditto", "-c", "-k", "--keepParent", rel / "Glide.app", rel / f"Glide-{VERSION}.zip"])
    listing = gate.inspect_output(gate.run_tool(["/usr/bin/zipinfo", "-1", rel / f"Glide-{VERSION}.zip"]), "archive list").split("\n")
    if any(n and (n.startswith("/") or ".." in n.split("/") or not (n.startswith("Glide.app/"))) for n in listing): raise Stop("outside", "archive paths")
    x = rel / ".check"; x.mkdir(); gate.run_tool(["/usr/bin/ditto", "-x", "-k", rel / f"Glide-{VERSION}.zip", x])
    for other in (rel / "Glide.app", x / "Glide.app"):
        if contents(other) != first or signed(other) != cd: raise Stop("binary-changed", str(other))
        inspect_bundle(other, plan)
    shutil.rmtree(x)      # the comparison copy this run extracted, so only one app is left
    old = [ROOT / "dist/Glide.app/Contents/MacOS/Glide", ROOT / ".cache/old/Glide-1.0.app/Contents/MacOS/Glide"]
    if any(p.is_file() and gate.digest(p) == first["Contents/MacOS/Glide"][0] for p in old): raise Stop("membership", "an old executable")
    facts = {"version": VERSION, "build": BUILD, "identifier": IDENTIFIER, "commit": git("rev-parse", "HEAD"), "architecture": gate.ARCH, "cdhash": cd, "libraries": libs, "imports": imports, "sources_scanned": count, "zip_sha256": gate.digest(rel / f"Glide-{VERSION}.zip"),
             "executable_sha256": first["Contents/MacOS/Glide"][0], "compiler": gate.run_tool([CLT / "swiftc", "--version"]).splitlines()[0], "sdk": SDK.name, "sources": sources}
    (rel / "CHANGELOG.md").write_text(gate.read_source(ROOT / "CHANGELOG.md")); (rel / "TEST_RESULTS.txt").write_text(tested); (rel / "SHA256SUMS").write_text(f"{facts['zip_sha256']}  Glide-{VERSION}.zip\n"); (rel / "build-facts.json").write_text(json.dumps(facts, indent=1)); print(json.dumps({k: v for k, v in facts.items() if k != "sources"}, indent=1)); print("BUILD VERIFIED", rel)


if __name__ == "__main__":
    try: main(sys.argv[1:])
    except Stop as s: print(f"BUILD STOPPED  {s}", file=sys.stderr); sys.exit(1)
