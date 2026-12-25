#!/usr/bin/python3 -I
"""Runs the three offline suites side by side. They don't depend on each other. Fails if any of them fails."""
import subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SUITES = [("gate.py", ["glide"], "GATE PASSED"), ("update_test.py", [], "UPDATE CHECKS PASSED"), ("sync_test.py", [], "SYNC CHECKS PASSED")]


def main():
    ps = [subprocess.Popen(["/usr/bin/python3", "-I", str(HERE / s), *a], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, text=True) for s, a, _ in SUITES]
    bad = 0
    for p, (name, _, mark) in zip(ps, SUITES):
        try: text = p.communicate(timeout=300)[0]
        except subprocess.TimeoutExpired: p.kill(); text = p.communicate()[0] + "\ntook too long"
        if p.returncode == 0 and mark in text: print("ok    " + next(l for l in text.splitlines() if mark in l))
        else: bad += 1; print(f"FAIL  {name}\n{text[-3000:]}")
    print("ALL CHECKS PASSED" if not bad else f"{bad} of {len(SUITES)} suites failed"); return 1 if bad else 0


if __name__ == "__main__": sys.exit(main())
