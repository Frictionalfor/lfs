#!/usr/bin/env python3
"""Generate clean default PNG wallpapers (no external image libraries required)."""

import os
import struct
import sys
import zlib

WIDTH = 1280
HEIGHT = 800

PALETTES = {
    "midnight": ((24, 24, 37), (30, 58, 95), (137, 180, 250)),
    "daylight": ((230, 233, 239), (204, 214, 235), (30, 102, 245)),
    "amber": ((24, 21, 18), (62, 42, 24), (249, 226, 175)),
}


def _png_chunk(tag: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def write_gradient_png(path: str, c_top: tuple[int, int, int], c_bot: tuple[int, int, int], accent: tuple[int, int, int]) -> None:
    rows = bytearray()
    for y in range(HEIGHT):
        t = y / (HEIGHT - 1)
        r = int(c_top[0] + (c_bot[0] - c_top[0]) * t)
        g = int(c_top[1] + (c_bot[1] - c_top[1]) * t)
        b = int(c_top[2] + (c_bot[2] - c_top[2]) * t)

        # Subtle horizontal horizon accent band + faint grid
        row = bytearray([0])
        base_pixel = bytes((r, g, b))
        if y % 64 == 0:
            ar = (r * 9 + accent[0]) // 10
            ag = (g * 9 + accent[1]) // 10
            ab = (b * 9 + accent[2]) // 10
            line = bytes((ar, ag, ab)) * WIDTH
        else:
            line = base_pixel * WIDTH
        row.extend(line)
        rows.extend(row)

    ihdr = struct.pack(">IIBBBBB", WIDTH, HEIGHT, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(rows), level=6)
    png = b"\x89PNG\r\n\x1a\n" + _png_chunk(b"IHDR", ihdr) + _png_chunk(b"IDAT", idat) + _png_chunk(b"IEND", b"")
    with open(path, "wb") as fh:
        fh.write(png)


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <output-dir>", file=sys.stderr)
        return 1
    out_dir = sys.argv[1]
    os.makedirs(out_dir, exist_ok=True)
    for name, (c1, c2, acc) in PALETTES.items():
        write_gradient_png(os.path.join(out_dir, f"{name}.png"), c1, c2, acc)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
