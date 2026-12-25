#!/usr/bin/python3 -I
"""Sets the next version everywhere it is written, and starts its entry in the changelog.

Usage: version.py 1.7.0     The build number goes up by one. Nothing is written unless every place was found.
"""
import datetime, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main(argv, root=ROOT):
    if len(argv) != 1 or not re.fullmatch(r"\d+\.\d+\.\d+", argv[0]): print(__doc__); return 2
    new = argv[0]; found = re.search(r'^VERSION, BUILD, IDENTIFIER = "([\d.]+)", "(\d+)"', (root / "Scripts/build_app.py").read_text(), re.M)
    if not found: print("no version in Scripts/build_app.py"); return 1
    old, build = found.groups(); number = lambda v: tuple(map(int, v.split("."))); up = str(int(build) + 1)
    if number(new) <= number(old): print(f"{new} isn't newer than {old}"); return 1
    d = datetime.date.today(); day = f"{d.day} {d:%B %Y}"
    places = [
        ("Scripts/build_app.py", f'IDENTIFIER = "{old}", "{build}"', f'IDENTIFIER = "{new}", "{up}"'),
        ("Resources/Info.plist", f"<key>CFBundleShortVersionString</key>\n\t<string>{old}<", f"<key>CFBundleShortVersionString</key>\n\t<string>{new}<"),
        ("Resources/Info.plist", f"<key>CFBundleVersion</key>\n\t<string>{build}<", f"<key>CFBundleVersion</key>\n\t<string>{up}<"),
        ("Resources/Info.plist", f"<string>Glide {old}<", f"<string>Glide {new}<"),
        ("Offline/main.swift", f"offline {old}:", f"offline {new}:"),
        ("README.md", f">Version {old}<", f">Version {new}<"),
        ("docs/STATUS.md", f"Version {old} ({build}), ", f"Version {new} ({up}), "),
        ("CHANGELOG.md", f"## {old} ({build}), ", f"## {new} ({up}), {day}\n\nDescribe the change here.\n\n## {old} ({build}), "),
    ]
    texts = {}
    for path, a, b in places:
        t = texts.get(path) or (root / path).read_text()
        if t.count(a) != 1: print(f"{path}: expected the old version once, found it {t.count(a)} times. Nothing was changed"); return 1
        texts[path] = t.replace(a, b)
    texts["docs/STATUS.md"] = re.sub(r"(Version [\d.]+ \(\d+\), )[^.]+\.", lambda m: m[1] + day + ".", texts["docs/STATUS.md"], count=1)
    for path, t in texts.items(): (root / path).write_text(t)
    print(f"{old} ({build}) → {new} ({up}). Now describe the change in CHANGELOG.md"); return 0


if __name__ == "__main__": sys.exit(main(sys.argv[1:]))
