#!/usr/bin/python3 -I
"""Builds a supervised trial of Practice for the owner's own hands, and with --run opens it for at most ten minutes.

It is not Glide: no event filter, no keys or levels, no permission, no saved settings or layouts, no login item, no updater.
From the live modules it takes only the touch reader and the touch bridge, exactly as Glide uses them. Everything else is
the stand-ins of Render/Stubs. It refuses to open while Glide or Brink is running, because two readers must not compete.
"""
import importlib.util, os, re, subprocess, sys
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "Scripts" / f"{name}.py"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m


def main(argv):
    if argv not in ([], ["--run"]): sys.exit(__doc__)
    b = load("build_app"); gate = b.gate; gate.check_environment(os.environ); work = gate.private_dir("trial"); obj = work / "out"; obj.mkdir(); cache = ROOT / ".build" / "gate-cache"
    live = gate.read_source(ROOT / "Sources/MacCapture/LiveCapture.swift"); part = re.fullmatch(r".*// BEGIN TOUCH READER[^\n]*\n(.*)// END TOUCH READER\n.*", live, re.S)
    if not part: raise gate.Stop("malformed", "the touch reader isn't marked")
    reader = work / "TouchReader.swift"; reader.write_text("import Foundation\nimport MacInput\nimport PadCore\nimport TouchBridge\n\n" + part.group(1))
    mods = [("PadCore", "Sources/PadCore"), ("MacInput", "Sources/MacInput"), ("GlideCore", "Sources/GlideCore"), ("MacCapture", "Render/Stubs/MacCapture"), ("MacActions", "Render/Stubs/MacActions"), ("GlideUI", "Sources/GlideUI")]
    files = {n: sorted((ROOT / d).glob("*.swift")) for n, d in mods}; files["MacCapture"].append(reader); everything = [p for f in files.values() for p in f] + [ROOT / "Trial/main.swift"]
    b.scan_sources(everything); ban = re.compile(r"tapCreate|CGEventSource|\.post\(tap|AXIsProcess|AXUIElement|AudioObject|sb_[a-z]|IOService|\bProcess\(")
    for p in everything:
        m = ban.search(gate.read_source(p))
        if m: raise gate.Stop("forbidden-name", f"{p.name}: {m.group(0)} has no place in the trial")
    target = f"{gate.ARCH}-apple-macosx14.0"; bridge = ROOT / "Sources/TouchBridge"; o = obj / "bridge.o"
    gate.run_tool([gate.CLT / "clang", "-isysroot", gate.SDK, "-target", target, "-std=c17", "-O2", "-Wall", "-Wextra", "-Werror", "-I", bridge / "include", "-c", bridge / "touchbridge.c", "-o", o], cwd=work); objects = [o]
    base = [gate.CLT / "swiftc", "-sdk", gate.SDK, "-target", target, "-swift-version", "5", "-module-cache-path", cache, "-I", obj, "-I", bridge / "include", "-enable-testing", "-O", "-no-stdlib-rpath"]
    for n, _ in mods:
        o = obj / f"{n}.o"; gate.run_tool(base + ["-parse-as-library", "-module-name", n, "-emit-module", "-emit-module-path", obj / f"{n}.swiftmodule", "-wmo", "-c", *files[n], "-o", o], cwd=work); objects.append(o)
    exe = obj / "Glide trial"; gate.run_tool(base + ["-module-name", "Trial", ROOT / "Trial/main.swift", *objects, "-framework", "AppKit", "-framework", "SwiftUI", "-framework", "ServiceManagement", "-o", exe], cwd=work)
    bad = re.findall(r"_(?:CGEventTap\w+|CGEventPost\w*|CGWarp\w+|CGAssociate\w+|CGDisplay(?:Hide|Show)Cursor|AXUI\w+|AXIs\w+|AudioObject\w+|posix_spawn\w*)", gate.run_tool([gate.CLT / "nm", "-u", exe]))
    if bad: raise gate.Stop("forbidden-symbol", " ".join(sorted(set(bad))))
    q = lambda s: '"' + str(s) + '"'; home = Path.home() / "Library"; sb = work / "sandbox.sb"
    sb.write_text("\n".join(["(version 1)", "(allow default)", "(deny file-write*)", '(allow file-write* (literal "/dev/null"))', "(deny network*)", "(deny process-fork)", "(deny process-exec*)", f"(allow process-exec* (literal {q(exe)}))", "(deny signal (target others))", "(deny appleevent-send)",
        f"(deny file-read* (subpath {q(home / 'Application Support/Glide')}) (literal {q(home / 'Preferences/app.glide.trackpad.plist')}))", '(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon"))']))
    print(f"trial built and checked, sha256 {gate.digest(exe)[:16]}", flush=True)
    if not argv: return
    ps = gate.run_tool(["/bin/ps", "-axo", "comm="])
    if re.search(r"/(Glide|Brink)$", ps, re.M): raise gate.Stop("usage", "Glide or Brink is running. Quit it from its menu bar icon first")
    r = subprocess.run([gate.tool("/usr/bin/sandbox-exec"), "-f", str(sb), str(exe)], stdin=subprocess.DEVNULL, timeout=660); print(f"trial ended, exit {r.returncode}")


if __name__ == "__main__":
    try: main(sys.argv[1:])
    except Exception as e: print(f"TRIAL STOPPED  {e}", file=sys.stderr); sys.exit(1)
