#!/usr/bin/python3 -I
"""Draws Resources/AppIcon.icns from the numbers in Resources/design/Glide.svg. Uses no image library and starts no app.

Usage: make_icon.py OUTPUT_FOLDER    writes the ten sizes and AppIcon.icns there. Copy the result by hand after looking.
"""
import concurrent.futures, math, struct, subprocess, sys, zlib
from pathlib import Path

DOTS = [(303, 631, 10), (327, 589, 12), (360, 555, 14), (403, 533, 16), (451, 519, 18), (503, 507, 20), (558, 491, 23), (609, 465, 26)]
END, LIGHT, DOT, RIM, WELL = (681, 418, 58), (0x75, 0xE2, 0xFF), (0x64, 0xB8, 0xFF), (0x36, 0x46, 0x66), (0x10, 0x1A, 0x30)
SIZES = [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"), (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")]


def draw(size):
    """One pixel per point, edges blended by distance. Small sizes get a stronger outline and fewer, larger dots."""
    u = size / 1024; line, dots, end, rim = 15, DOTS, END, True
    if size <= 16: line, dots, end, rim = 34, [], (640, 470, 100), False
    elif size <= 32: line, dots, end, rim = 26, [(370, 600, 34), (490, 535, 40)], (650, 450, 80), False
    elif size <= 64: line, dots, end = 20, [(330, 605, 18), (400, 545, 24), (490, 515, 30), (580, 475, 34)], (681, 418, 66)
    half, corner = (448, 203) if size <= 64 else (451, 206)      # small tiles end on whole pixels
    def box(x, y, cx, cy, hw, hh, r): qx, qy = abs(x - cx) - hw + r, abs(y - cy) - hh + r; return math.hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - r
    cover = lambda d: min(max(0.5 - d * u, 0), 1)
    def blend(a, b, t): t = min(max(t, 0), 1); return [p + (q - p) * t for p, q in zip(a, b)]
    out = bytearray(size * size * 4)
    for py in range(size):
        y = (py + 0.5) / u
        for px in range(size):
            x = (px + 0.5) / u; d = box(x, y, 512, 512, half, half, corner); a = cover(d)
            if a <= 0: continue
            c = blend((0x26, 0x34, 0x50), (0x09, 0x0E, 0x1A), ((x - 64) / 896 * 0.35 + (y - 64) / 896) / 1.1225)
            if rim: c = blend(c, RIM, cover(-d - 6)) if d > -8 else c
            q = box(x, y, 512, 512, 318, 211, 78)
            if q < line + 4:
                c = blend(c, WELL, cover(q))
                c = blend(c, blend((0x89, 0xD8, 0xFE), (0x56, 0x81, 0xFF), ((x - 194) / 636 * 0.4 + (y - 301) / 422) / 1.16), cover(abs(q) - line))
                if q < 0:
                    for dx, dy, r in dots: c = blend(c, DOT, cover(math.hypot(x - dx, y - dy) - r))
                    c = blend(c, LIGHT, cover(math.hypot(x - end[0], y - end[1]) - end[2]))
            i = (py * size + px) * 4; out[i:i + 4] = bytes([int(v + 0.5) for v in c] + [int(a * 255 + 0.5)])
    raw = b"".join(b"\0" + bytes(out[y * size * 4:(y + 1) * size * 4]) for y in range(size)); chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return size, b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", size, size, 8, 6, 0, 0, 0)) + chunk(b"sRGB", b"\0") + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


if __name__ == "__main__":
    if len(sys.argv) != 2: sys.exit(__doc__)
    folder = Path(sys.argv[1]); s = folder / "AppIcon.iconset"; s.mkdir(parents=True)
    with concurrent.futures.ProcessPoolExecutor(4) as pool: done = dict(pool.map(draw, sorted({n for n, _ in SIZES}, reverse=True)))
    for n, name in SIZES: (s / f"icon_{name}.png").write_bytes(done[n])
    subprocess.run(["/usr/bin/iconutil", "-c", "icns", str(s), "-o", str(folder / "AppIcon.icns")], check=True); print(f"wrote {folder}/AppIcon.icns")
