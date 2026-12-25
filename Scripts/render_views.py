#!/usr/bin/python3 -I
"""Draws the app's real views into .build/render, for looking at. It is not Glide and can't become it.

Usage: render_views.py [PREFIX]    only the pictures whose name starts with PREFIX
       render_views.py --menu      runs the real menu bar code instead, and checks that the panel and windows stay open

The two live modules (MacCapture, MacActions) and the touch bridge are left out and replaced by the stand-ins in
Render/Stubs, so the program has no code for touches, keys, levels or permissions. The sandbox refuses writing outside
its own folder, starting programs, signals, Apple events, saved preferences and the network.
"""
import importlib.util, os, re, sys
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "Scripts" / f"{name}.py"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m


def main(argv):
    menu = argv == ["--menu"]; program = ROOT / ("MenuTest" if menu else "Render") / "main.swift"
    b = load("build_app"); gate = b.gate; gate.check_environment(os.environ); work = gate.private_dir("render"); obj = work / "out"; obj.mkdir(); pics = work / "pictures"; pics.mkdir(); cache = ROOT / ".build" / "gate-cache"
    mods = [("PadCore", "Sources/PadCore"), ("MacInput", "Sources/MacInput"), ("GlideCore", "Sources/GlideCore"), ("MacCapture", "Render/Stubs/MacCapture"), ("MacActions", "Render/Stubs/MacActions"), ("GlideUI", "Sources/GlideUI")]
    files = {n: sorted((ROOT / d).glob("*.swift")) for n, d in mods}; everything = [p for f in files.values() for p in f] + [program]
    b.scan_sources(everything)
    live = re.compile(r"tapCreate|CGEventSource|\.post\(tap|AXIsProcess|AXUIElement|AudioObject|tb_start|sb_|IOKit|TouchBridge|\bProcess\(")
    for p in everything:
        m = live.search(gate.read_source(p))
        if m: raise gate.Stop("forbidden-name", f"{p.name}: {m.group(0)} has no place in a drawing program")
    base = [gate.CLT / "swiftc", "-sdk", gate.SDK, "-target", f"{gate.ARCH}-apple-macosx14.0", "-swift-version", "5", "-module-cache-path", cache, "-I", obj, "-enable-testing", "-Onone", "-no-stdlib-rpath"]; objects = []
    for n, _ in mods:
        o = obj / f"{n}.o"; gate.run_tool(base + ["-parse-as-library", "-module-name", n, "-emit-module", "-emit-module-path", obj / f"{n}.swiftmodule", "-wmo", "-c", *files[n], "-o", o], cwd=work); objects.append(o)
    exe = obj / "render"; gate.run_tool(base + ["-module-name", "Render", program, *objects, "-framework", "AppKit", "-framework", "SwiftUI", "-framework", "ServiceManagement", "-o", exe], cwd=work)
    names = gate.run_tool([gate.CLT / "nm", "-u", exe]); bad = re.findall(r"_(?:CGEventTap\w+|CGEventPost\w*|CGWarp\w+|CGAssociate\w+|AXUI\w+|AXIs\w+|AudioObject\w+|MT\w+|dlopen|posix_spawn\w*)", names)
    # dlsym is in the compiler's own version check, so it is looked for in our objects.
    bad += [f"{o.name}: dlsym" for o in objects if "_dlsym" in gate.run_tool([gate.CLT / "nm", "-u", o])]
    if bad: raise gate.Stop("forbidden-symbol", " ".join(sorted(set(bad))))
    q = lambda s: '"' + str(s) + '"'; sb = work / "sandbox.sb"
    sb.write_text("\n".join(["(version 1)", "(allow default)", "(deny file-write*)", f"(allow file-write* (subpath {q(pics)}) (literal \"/dev/null\"))", "(deny network*)", "(deny process-fork)", f"(deny process-exec*)", f"(allow process-exec* (literal {q(exe)}))", "(deny signal)", "(deny appleevent-send)",
        f"(deny file-read* (subpath {q(Path.home() / 'Library/Application Support/Glide')}))", '(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon") (global-name "com.apple.tccd") (global-name "com.apple.tccd.system"))']))
    code, text = gate.supervise([gate.tool("/usr/bin/sandbox-exec"), "-f", sb, exe, *([] if menu else [pics, *argv])], wall=150, cpu=150)
    if menu: print(text); sys.exit(0 if code == 0 and "FINISHED 0 wrong" in text else 1)
    print("\n".join(l for l in text.splitlines() if re.match(r"[\w-]+ \d+x\d+ pt|NO IMAGE|RENDERED|Fatal", l) or "fatal" in l.lower())); print(f"exit {code}, pictures in {pics}")
    if code or "RENDERED" not in text: print(text[-1500:]); sys.exit(1)


if __name__ == "__main__":
    try: main(sys.argv[1:])
    except Exception as e: print(f"RENDER STOPPED  {e}", file=sys.stderr); sys.exit(1)
