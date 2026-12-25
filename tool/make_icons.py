"""Draws the app icon for every platform: a white play triangle on purple.

Run from the project folder: python tool/make_icons.py
Needs only Python itself.
"""
import math
import struct
import zlib

TOP, BOTTOM = (0x9A, 0x6B, 0xF5), (0x5F, 0x35, 0xC4)
# Points right. Placed so that its centre of mass is the icon's centre.
TRIANGLE = [(0.395, 0.315), (0.395, 0.685), (0.71, 0.5)]
ROUNDING = 0.035


def triangle_distance(x, y):
    best, inside = 9.0, True
    for i in range(3):
        (ax, ay), (bx, by) = TRIANGLE[i], TRIANGLE[(i + 1) % 3]
        ex, ey, px, py = bx - ax, by - ay, x - ax, y - ay
        t = max(0, min(1, (px * ex + py * ey) / (ex * ex + ey * ey)))
        best = min(best, math.hypot(px - t * ex, py - t * ey))
        inside = inside and ex * py - ey * px <= 0
    return -best if inside else best


def draw(size):
    """RGBA rows with smooth edges."""
    rows = []
    for j in range(size):
        row = bytearray()
        for i in range(size):
            x, y = (i + 0.5) / size, (j + 0.5) / size
            disc = 0.5 + (0.48 - math.hypot(x - 0.5, y - 0.5)) * size
            tri = 0.5 + (ROUNDING - triangle_distance(x, y)) * size
            disc, tri = max(0, min(1, disc)), max(0, min(1, tri))
            for a, b in zip(TOP, BOTTOM):
                c = a + (b - a) * y
                row.append(round(c + (255 - c) * tri))
            row.append(round(255 * disc))
        rows.append(bytes(row))
    return rows


def png(size):
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    raw = b"".join(b"\0" + r for r in draw(size))
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def bmp(size):
    pixels = b"".join(
        bytes(v for i in range(0, len(r), 4) for v in (r[i + 2], r[i + 1], r[i], r[i + 3]))
        for r in reversed(draw(size)))
    mask = bytes(((size + 31) // 32 * 4) * size)
    return struct.pack("<IiiHHIIiiII", 40, size, size * 2, 1, 32, 0,
                       len(pixels) + len(mask), 0, 0, 0, 0) + pixels + mask


def ico(path):
    sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    images = [png(s) if s == 256 else bmp(s) for s in sizes]
    offset = 6 + 16 * len(sizes)
    out = struct.pack("<HHH", 0, 1, len(sizes))
    for s, data in zip(sizes, images):
        out += struct.pack("<BBBBHHII", s % 256, s % 256, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    with open(path, "wb") as f:
        f.write(out + b"".join(images))


ico("windows/runner/resources/app_icon.ico")
for size in [16, 32, 64, 128, 256, 512, 1024]:
    with open(f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png", "wb") as f:
        f.write(png(size))
for name, size in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)]:
    with open(f"android/app/src/main/res/mipmap-{name}/ic_launcher.png", "wb") as f:
        f.write(png(size))
