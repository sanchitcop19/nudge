#!/usr/bin/env python3
"""Generate Nudge's AppIcon PNGs using only the Python standard library.

Draws a diagonal purple->orange gradient with a simple white bell
(dome + flared body + rim + clapper) computed as per-row spans, then
downsamples to the macOS icon sizes. Run: python3 tools/make_icon.py
"""
import json
import os
import struct
import zlib

SIZE = 1024
OUT = os.path.join(os.path.dirname(__file__), "..", "Resources", "Assets.xcassets", "AppIcon.appiconset")


def bell_spans(y):
    spans = []
    # Dome: ellipse centred (512, 430), radii (210, 190).
    dy = (y - 430) / 190.0
    if -1.0 <= dy <= 1.0:
        half = 210 * (1 - dy * dy) ** 0.5
        spans.append((512 - half, 512 + half))
    # Flared body: y 430..760, half-width 185 -> 275.
    if 430 <= y <= 760:
        half = 185 + (y - 430) / 330.0 * 90
        spans.append((512 - half, 512 + half))
    # Rim: y 730..795, half-width 300.
    if 730 <= y <= 795:
        spans.append((512 - 300, 512 + 300))
    # Clapper: circle centred (512, 845), r 62.
    dy2 = (y - 845) / 62.0
    if -1.0 <= dy2 <= 1.0:
        half = 62 * (1 - dy2 * dy2) ** 0.5
        spans.append((512 - half, 512 + half))
    return spans


def in_bell(x, spans):
    return any(a <= x <= b for a, b in spans)


def pixel(x, y):
    # Diagonal gradient: violet (124,58,237) -> orange (249,115,22).
    t = (x + y) / (2 * SIZE)
    t = max(0.0, min(1.0, t))
    r = int(124 + (249 - 124) * t)
    g = int(58 + (115 - 58) * t)
    b = int(237 + (22 - 237) * t)
    return r, g, b


def render(size):
    """Render at `size`; the bell geometry scales from the 1024 master."""
    scale = size / SIZE
    rows = []
    for yy in range(size):
        master_y = int(yy / scale)
        spans = bell_spans(master_y)
        spans = [(a * scale, b * scale) for a, b in spans]
        raw = bytearray(b"\x00")
        for xx in range(size):
            if in_bell(xx, spans):
                raw += bytes((255, 255, 255))
            else:
                raw += bytes(pixel(int(xx / scale), master_y))
        rows.append(bytes(raw))
    return b"".join(rows)


def write_png(path, size, raw):
    def chunk(kind, data):
        c = kind + data
        return struct.pack(">I", len(data)) + c + struct.pack(">I", zlib.crc32(c) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def main():
    os.makedirs(OUT, exist_ok=True)
    images = []
    # iOS universal 1024.
    write_png(os.path.join(OUT, "icon-1024.png"), 1024, render(1024))
    images.append({"filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"})
    # macOS sizes: point size x scale -> pixel file.
    mac = [(16, "1x", 16), (16, "2x", 32), (32, "1x", 32), (32, "2x", 64),
           (128, "1x", 128), (128, "2x", 256), (256, "1x", 256), (256, "2x", 512), (512, "1x", 512), (512, "2x", 1024)]
    needed = sorted({px for _, _, px in mac if px != 1024})
    for px in needed:
        write_png(os.path.join(OUT, f"icon-{px}.png"), px, render(px))
    for point, scale, px in mac:
        images.append({"filename": f"icon-{px}.png", "idiom": "mac", "scale": scale, "size": f"{point}x{point}"})
    contents = {"images": images, "info": {"author": "nudge-tools", "version": 1}}
    with open(os.path.join(OUT, "Contents.json"), "w") as f:
        json.dump(contents, f, indent=2)
    print("wrote icons to", OUT)


if __name__ == "__main__":
    main()
