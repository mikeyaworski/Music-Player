"""Draws the app icon for every platform, in every accent color.

Run from the project folder: python tool/make_icons.py
Needs only Python itself.
"""
import math
import os
import struct
import zlib

# Top and bottom of the background, behind a white note. Android's newer icons
# have the same colors and shape in res/drawable.
COLORS = {
    "purple": ((0x9A, 0x6B, 0xF5), (0x5F, 0x35, 0xC4)),
    "blue": ((0x55, 0x9D, 0xFF), (0x1C, 0x5F, 0xCC)),
    "green": ((0x20, 0xCC, 0x5E), (0x0C, 0x8C, 0x3C)),
    "red": ((0xFA, 0x65, 0x6E), (0xC2, 0x26, 0x32)),
}
# A note with a play triangle for a flag, on a square of 100 by 100. It is then
# scaled around its middle, which goes to the middle of the icon.
MIDDLE, SCALE = (50.3, 51.2), 1.4
HEAD, RADII, TILT = (40.5, 67.0), (10.5, 8.0), math.radians(-20)
STEM, STEM_BOTTOM = 48.0, 65.5
FLAG = [(48.0, 30.0), (48.0, 53.0), (67.5, 41.5)]
ROUNDING = 2.75  # Also half the width of the stem.


def flag_distance(x, y):
    best, inside = 1e9, True
    for i in range(3):
        (ax, ay), (bx, by) = FLAG[i], FLAG[(i + 1) % 3]
        ex, ey, px, py = bx - ax, by - ay, x - ax, y - ay
        t = max(0, min(1, (px * ex + py * ey) / (ex * ex + ey * ey)))
        best = min(best, math.hypot(px - t * ex, py - t * ey))
        inside = inside and ex * py - ey * px <= 0
    return (-best if inside else best) - ROUNDING


def head_distance(x, y):
    """Close enough near the edge, which is all that matters."""
    x, y = x - HEAD[0], y - HEAD[1]
    u = x * math.cos(TILT) + y * math.sin(TILT)
    v = y * math.cos(TILT) - x * math.sin(TILT)
    a = math.hypot(u / RADII[0], v / RADII[1])
    b = math.hypot(u / RADII[0] ** 2, v / RADII[1] ** 2)
    return a * (a - 1) / b if b else -RADII[1]


def stem_distance(x, y):
    return max(abs(x - STEM) - ROUNDING, y - STEM_BOTTOM, FLAG[0][1] - y)


def note_distance(x, y):
    """How far outside of the note a point of the icon is, in icon sizes."""
    x = (x - 0.5) * 100 / SCALE + MIDDLE[0]
    y = (y - 0.5) * 100 / SCALE + MIDDLE[1]
    return min(d(x, y) for d in (flag_distance, head_distance, stem_distance)) * SCALE / 100


def draw(size, color):
    """RGBA rows with smooth edges."""
    rows = []
    for j in range(size):
        row = bytearray()
        for i in range(size):
            x, y = (i + 0.5) / size, (j + 0.5) / size
            disc = 0.5 + (0.48 - math.hypot(x - 0.5, y - 0.5)) * size
            note = 0.5 - note_distance(x, y) * size
            disc, note = max(0, min(1, disc)), max(0, min(1, note))
            for a, b in zip(*COLORS[color]):
                c = a + (b - a) * y
                row.append(round(c + (255 - c) * note))
            row.append(round(255 * disc))
        rows.append(bytes(row))
    return rows


def png(size, color):
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    raw = b"".join(b"\0" + r for r in draw(size, color))
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def bmp(size, color):
    pixels = b"".join(
        bytes(v for i in range(0, len(r), 4) for v in (r[i + 2], r[i + 1], r[i], r[i + 3]))
        for r in reversed(draw(size, color)))
    mask = bytes(((size + 31) // 32 * 4) * size)
    return struct.pack("<IiiHHIIiiII", 40, size, size * 2, 1, 32, 0,
                       len(pixels) + len(mask), 0, 0, 0, 0) + pixels + mask


def ico(path, color):
    sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    images = [png(s, color) if s == 256 else bmp(s, color) for s in sizes]
    offset = 6 + 16 * len(sizes)
    out = struct.pack("<HHH", 0, 1, len(sizes))
    for s, data in zip(sizes, images):
        out += struct.pack("<BBBBHHII", s % 256, s % 256, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    with open(path, "wb") as f:
        f.write(out + b"".join(images))


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


# Purple is the icon that the app comes with; the others replace it.
for color in COLORS:
    suffix = "" if color == "purple" else f"_{color}"
    ico(f"windows/runner/resources/app_icon{suffix}.ico", color)
    for name, size in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)]:
        write(f"android/app/src/main/res/mipmap-{name}/ic_launcher{suffix}.png", png(size, color))
    if suffix:
        write(f"macos/Runner/Assets.xcassets/Icon-{color}.imageset/icon.png", png(512, color))
for size in [16, 32, 64, 128, 256, 512, 1024]:
    write(f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png", png(size, "purple"))
