#!/usr/bin/env python3
"""Renders the background of the installer disk image (drag the app to Applications).

    pip install pillow
    python3 scripts/render-dmg-background.py [path/to/font.otf]

Writes Support/dmg-background.png (640x400) and Support/dmg-background@2x.png (1280x800).
Both are committed, so building the .dmg needs neither Python nor Pillow. The icon positions
used here must match the ones in scripts/build-dmg.sh (app at x=160, Applications at x=480,
both at y=190, in points from the top left).
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
WIDTH, HEIGHT = 640, 400
ICON_Y = 190


def font(path: str | None, size: int) -> ImageFont.FreeTypeFont:
    candidates = [path] if path else []
    candidates += [
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/usr/share/fonts/opentype/inter/Inter-Medium.otf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).exists():
            return ImageFont.truetype(candidate, size)
    return ImageFont.load_default(size)


def render(scale: int, font_path: str | None) -> Image.Image:
    s = scale
    image = Image.new("RGB", (WIDTH * s, HEIGHT * s), (246, 247, 250))
    draw = ImageDraw.Draw(image)

    # Soft vertical gradient.
    for y in range(HEIGHT * s):
        t = y / (HEIGHT * s)
        shade = int(250 - 10 * t)
        draw.line([(0, y), (WIDTH * s, y)], fill=(shade, shade + 1, min(255, shade + 4)))

    title = font(font_path, 22 * s)
    note = font(font_path, 12 * s)
    draw.text((WIDTH * s / 2, 44 * s), "Drag Reminders MCP to Applications", font=title,
              fill=(40, 44, 52), anchor="mm")

    # Arrow between the two icons.
    color = (0, 122, 255)
    y = ICON_Y * s
    x0, x1 = 250 * s, 390 * s
    draw.line([(x0, y), (x1 - 14 * s, y)], fill=color, width=6 * s)
    draw.polygon([(x1, y), (x1 - 22 * s, y - 14 * s), (x1 - 22 * s, y + 14 * s)], fill=color)

    lines = [
        "Then open Reminders MCP from your Applications folder.",
        "First launch: System Settings › Privacy & Security › Open Anyway.",
    ]
    for i, line in enumerate(lines):
        draw.text((WIDTH * s / 2, (330 + i * 20) * s), line, font=note, fill=(95, 100, 110), anchor="mm")
    return image


def main() -> None:
    font_path = sys.argv[1] if len(sys.argv) > 1 else None
    render(1, font_path).save(ROOT / "Support/dmg-background.png", optimize=True)
    render(2, font_path).save(ROOT / "Support/dmg-background@2x.png", optimize=True)


if __name__ == "__main__":
    main()
