#!/usr/bin/env python3
"""Lays shots side by side, each captioned with its file name, in one PNG.

    scripts/contact-sheet.py <out.png> <shot.png> ...

Used for the mockups' contact sheets (scripts/shoot-mockups.sh writes the
shots). Needs Pillow.
"""

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

WIDTH = 402  # each shot's width on the sheet, in pixels: the iPhone 17's points
GAP = 24
CAPTION = 34
COLUMNS = 8


def main() -> None:
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    out, shots = Path(sys.argv[1]), [Path(p) for p in sys.argv[2:]]
    images = [Image.open(p).convert("RGB") for p in shots]
    height = max(round(im.height * WIDTH / im.width) for im in images)
    columns = min(COLUMNS, len(images))
    rows = -(-len(images) // columns)
    sheet = Image.new(
        "RGB",
        (GAP + columns * (WIDTH + GAP), GAP + rows * (height + CAPTION + GAP)),
        (236, 236, 240),
    )
    draw = ImageDraw.Draw(sheet)
    try:
        font = ImageFont.truetype("/System/Library/Fonts/SFNSMono.ttf", 15)
    except OSError:
        font = ImageFont.load_default()
    for index, (path, image) in enumerate(zip(shots, images)):
        x = GAP + (index % columns) * (WIDTH + GAP)
        y = GAP + (index // columns) * (height + CAPTION + GAP)
        draw.text((x, y + 6), path.stem, fill=(40, 40, 46), font=font)
        shot = image.resize((WIDTH, round(image.height * WIDTH / image.width)), Image.LANCZOS)
        sheet.paste(shot, (x, y + CAPTION))
    sheet.save(out, optimize=True)


if __name__ == "__main__":
    main()
