"""Draw resources/ribbon.png: "RN" over "EI" in a pixel font, light text with
a dark outline on a transparent background. The plugins window shows it at
18x18 by default (scaled up to ~50x50). Pure Python, no image library needed.

Usage:  python tools/make_ribbon_icon.py
"""
import os
import struct
import zlib

FONT = {  # 5x7 pixel glyphs
    "R": ["1111.", "1...1", "1...1", "1111.", "1.1..", "1..1.", "1...1"],
    "N": ["1...1", "11..1", "1.1.1", "1..11", "1...1", "1...1", "1...1"],
    "E": ["11111", "1....", "1....", "1111.", "1....", "1....", "11111"],
    "I": ["11111", "..1..", "..1..", "..1..", "..1..", "..1..", "11111"],
}
SIZE, SCALE = 36, 2
TEXT = (230, 190, 90, 255)     # gold
OUTLINE = (20, 15, 10, 255)


def render():
    px = [[(0, 0, 0, 0)] * SIZE for _ in range(SIZE)]
    lines = ["RN", "EI"]
    glyph_w, glyph_h, gap = 5 * SCALE, 7 * SCALE, 4
    block_w = 2 * glyph_w + gap
    block_h = 2 * glyph_h + gap
    x0, y0 = (SIZE - block_w) // 2, (SIZE - block_h) // 2
    on = set()
    for li, line in enumerate(lines):
        for ci, ch in enumerate(line):
            gx, gy = x0 + ci * (glyph_w + gap), y0 + li * (glyph_h + gap)
            for r, row in enumerate(FONT[ch]):
                for c, bit in enumerate(row):
                    if bit == "1":
                        for dy in range(SCALE):
                            for dx in range(SCALE):
                                on.add((gx + c * SCALE + dx, gy + r * SCALE + dy))
    for (x, y) in on:  # outline first
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                nx, ny = x + dx, y + dy
                if 0 <= nx < SIZE and 0 <= ny < SIZE:
                    px[ny][nx] = OUTLINE
    for (x, y) in on:
        px[y][x] = TEXT
    return px


def write_png(path, px):
    raw = b"".join(b"\x00" + b"".join(struct.pack("4B", *p) for p in row) for row in px)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


if __name__ == "__main__":
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = os.path.join(root, "resources", "ribbon.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    write_png(out, render())
    print("wrote", out)
