#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
"""Generates AppIcon.icns for Alley Cat macOS using CGA Palette 1 High-Intensity pixel art."""

import os
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

# 16x16 pixel-art Alley Cat silhouette in IBM 5153 CGA colors
# Legend:
#  . = Deep night sky (#070B1E)
#  B = Night border (#12224A)
#  C = Light Cyan (#55FFFF)
#  M = Light Magenta (#FF55FF)
#  W = White (#FFFFFF)
#  K = Black (#000000)
GRID = [
    "BBBBBBBBBBBBBBBB",
    "B............WWB",
    "B...........WWWB",
    "B..KK.....KK.WWB",
    "B..KMK...KMK...B",
    "B..KMMKKKMMK...B",
    "B..KMKKKKKMK...B",
    "B..KCKKKKCKK...B",
    "B..KKKKKKKKK...B",
    "B...KKKKKKK....B",
    "B...KMMMMMK..KKB",
    "B..KKKKKKKKKKK.B",
    "B..KKKKKKKKK...B",
    "B..KK.KKK.KK...B",
    "BCCCCCCCCCCCCCCB",
    "BBBBBBBBBBBBBBBB",
]

PALETTE = {
    ".": (8, 12, 34, 255),
    "B": (18, 34, 74, 255),
    "C": (85, 255, 255, 255),
    "M": (255, 85, 255, 255),
    "W": (255, 255, 255, 255),
    "K": (12, 12, 16, 255),
}


def write_png_rgba(path: Path, size: int) -> None:
    src_h = len(GRID)
    src_w = len(GRID[0])
    rows = bytearray()
    corner_r = max(2, int(size * 0.18))

    for y in range(size):
        rows.append(0)  # PNG filter type 0 (None)
        sy = min(src_h - 1, (y * src_h) // size)
        row_str = GRID[sy]
        for x in range(size):
            sx = min(src_w - 1, (x * src_w) // size)
            r, g, b, a = PALETTE[row_str[sx]]
            # Rounded macOS icon mask
            dx = 0
            dy = 0
            if x < corner_r and y < corner_r:
                dx, dy = corner_r - x, corner_r - y
            elif x >= size - corner_r and y < corner_r:
                dx, dy = x - (size - corner_r - 1), corner_r - y
            elif x < corner_r and y >= size - corner_r:
                dx, dy = corner_r - x, y - (size - corner_r - 1)
            elif x >= size - corner_r and y >= size - corner_r:
                dx, dy = x - (size - corner_r - 1), y - (size - corner_r - 1)
            if dx * dx + dy * dy > corner_r * corner_r:
                r, g, b, a = 0, 0, 0, 0
            rows.extend((r, g, b, a))

    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(rows), level=9)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")
    path.write_bytes(png)


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} OUT_ICNS", file=sys.stderr)
        return 2
    out_icns = Path(sys.argv[1])
    out_icns.parent.mkdir(parents=True, exist_ok=True)

    sizes = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    with tempfile.TemporaryDirectory() as tmp:
        iconset = Path(tmp) / "AppIcon.iconset"
        iconset.mkdir()
        for filename, px in sizes:
            write_png_rgba(iconset / filename, px)
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(out_icns)], check=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
