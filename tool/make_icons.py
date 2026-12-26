"""Draws the app icon for every platform, in every accent color.

Run from the project folder: python tool/make_icons.py
Needs only Python itself.
"""
import math
import os
import struct
import zlib

# Top and bottom of the background, behind white bars. Android's newer icons
# have the same colors and shape in res/drawable.
COLORS = {
    "purple": ((0x9A, 0x6B, 0xF5), (0x5F, 0x35, 0xC4)),
    "blue": ((0x55, 0x9D, 0xFF), (0x1C, 0x5F, 0xCC)),
    "green": ((0x20, 0xCC, 0x5E), (0x0C, 0x8C, 0x3C)),
    "red": ((0xFA, 0x65, 0x6E), (0xC2, 0x26, 0x32)),
}
# The bars of an equalizer with round ends: where each is, and how far its ends
# reach from the middle, on a square of 100 by 100.
BARS = [(-23.2, 6.9), (-11.6, 15), (0, 23.2), (11.6, 12.9), (23.2, 18.5)]
HALF_WIDTH = 3.8


def bars_distance(x, y):
    """How far outside of the bars a point of the icon is, in icon sizes."""
    x, y = (x - 0.5) * 100, abs(y - 0.5) * 100
    return min(math.hypot(x - at, max(0, y - reach)) for at, reach in BARS) / 100 - HALF_WIDTH / 100


def draw(size, color):
    """RGBA rows with smooth edges."""
    rows = []
    for j in range(size):
        row = bytearray()
        for i in range(size):
            x, y = (i + 0.5) / size, (j + 0.5) / size
            disc = 0.5 + (0.48 - math.hypot(x - 0.5, y - 0.5)) * size
            bars = 0.5 - bars_distance(x, y) * size
            disc, bars = max(0, min(1, disc)), max(0, min(1, bars))
            for a, b in zip(*COLORS[color]):
                c = a + (b - a) * y
                row.append(round(c + (255 - c) * bars))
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
