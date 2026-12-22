#!/usr/bin/env python3
"""Draws everything that shows the mark: the icons of both apps and the window
of the disk image. The results are committed, so this only has to run after a
change of the mark. Runs anywhere: pip install pillow

    python3 assets/make-icons.py
"""

import io
import struct
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
INK, PAPER = (24, 24, 27, 255), (255, 255, 255, 255)
# x, y, height, on a tile of 512. The same numbers as in logo.svg.
BARS = [(120, 206, 100), (178, 166, 180), (236, 130, 252), (294, 166, 180), (352, 206, 100)]
# Five bars turn to mush at 16 pixels, three do not.
FEW = [(96, 192, 128), (224, 112, 288), (352, 192, 128)]


def bars(draw, box, scale, offset, colour):
    few = box <= 20
    width = 64 if few else 40
    for x, y, height in FEW if few else BARS:
        draw.rounded_rectangle(
            (offset + x * scale, offset + y * scale, offset + (x + width) * scale - 1, offset + (y + height) * scale - 1),
            width / 2 * scale, fill=colour,
        )


def tile(size, inset=0.0):
    many = 8 if size <= 256 else 4
    large = size * many
    image = Image.new("RGBA", (large, large))
    draw = ImageDraw.Draw(image)
    offset, scale = large * inset, large * (1 - 2 * inset) / 512
    draw.rounded_rectangle((offset, offset, large - offset - 1, large - offset - 1), 114 * scale, fill=INK)
    bars(draw, size, scale, offset, PAPER)
    return image.resize((size, size), Image.LANCZOS)


def png(image):
    data = io.BytesIO()
    image.save(data, "PNG", optimize=True)
    return data.getvalue()


def icns(path):
    # Apple's grid leaves a tenth free around the tile.
    kinds = [("icp4", 16), ("icp5", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
             ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)]
    body = b""
    for kind, size in kinds:
        data = png(tile(size, 0.04 if size <= 32 else 0.098))
        body += kind.encode() + struct.pack(">I", len(data) + 8) + data
    path.write_bytes(b"icns" + struct.pack(">I", len(body) + 8) + body)


def ico(path, images):
    header, body = struct.pack("<HHH", 0, 1, len(images)), b""
    start = 6 + 16 * len(images)
    for image in images:
        data = png(image)
        side = image.width % 256
        header += struct.pack("<BBBBHHII", side, side, 0, 0, 1, 32, len(data), start + len(body))
        body += data
    path.write_bytes(header + body)


def glyph(size, colour):
    """The bars alone, for the notification area of Windows."""
    many = 8
    image = Image.new("RGBA", (size * many, size * many))
    scale = size * many / 512 * 1.5
    bars(ImageDraw.Draw(image), size, scale, -size * many * 0.25, colour)
    return image.resize((size, size), Image.LANCZOS)


def background(factor):
    """What stands behind the two icons in the disk image."""
    image = Image.new("RGB", (660 * factor, 440 * factor), (246, 246, 247))
    draw = ImageDraw.Draw(image)
    # An arrow from the app to the folder.
    grey, y = (170, 170, 176), 178 * factor
    left, right, tip = 290 * factor, 370 * factor, 9 * factor
    draw.line((left, y, right, y), fill=grey, width=2 * factor)
    draw.line((right - tip, y - tip, right, y, right - tip, y + tip), fill=grey, width=2 * factor, joint="curve")
    fonts = Path("/usr/share/fonts/opentype/inter")
    bold = ImageFont.truetype(str(fonts / "Inter-SemiBold.otf"), 12 * factor)
    text = ImageFont.truetype(str(fonts / "Inter-Regular.otf"), 12 * factor)
    draw.line((56 * factor, 322 * factor, 604 * factor, 322 * factor), fill=(222, 222, 226), width=factor)
    for x, title, lines in (
        (56, "macOS warns on the first launch.",
         ("Click “Done”, then System Settings >", "Privacy & Security, at the bottom", "“Open Anyway”.")),
        (344, "Beim ersten Start warnt macOS.",
         ("«Fertig» klicken, dann Systemeinstellungen >", "Datenschutz & Sicherheit, ganz unten", "«Dennoch öffnen».")),
    ):
        draw.text((x * factor, 338 * factor), title, font=bold, fill=INK[:3])
        for index, line in enumerate(lines):
            draw.text((x * factor, (357 + 18 * index) * factor), line, font=text, fill=(90, 90, 98))
    return image


icns(ROOT / "assets/AppIcon.icns")
ico(ROOT / "assets/AppIcon.ico", [tile(size) for size in (16, 20, 24, 32, 40, 48, 64, 128, 256)])
ico(ROOT / "assets/tray-light.ico", [glyph(size, PAPER) for size in (16, 20, 24, 32, 40, 48)])
ico(ROOT / "assets/tray-dark.ico", [glyph(size, INK) for size in (16, 20, 24, 32, 40, 48)])
background(1).save(ROOT / "packaging/background.png", optimize=True)
background(2).save(ROOT / "packaging/background@2x.png", optimize=True)
