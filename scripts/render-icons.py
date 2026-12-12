#!/usr/bin/env python3
"""Renders the app icon and the GitHub social preview from docs/images/logo.svg.

    pip install cairosvg pillow
    python3 scripts/render-icons.py

Writes Support/AppIcon.icns, docs/images/logo-256.png and docs/images/social-preview.png.
The .icns is committed, so building the app needs neither Python nor these packages.
"""
import io
from pathlib import Path

import cairosvg
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
LOGO = ROOT / "docs/images/logo.svg"


def render(size: int) -> Image.Image:
    png = cairosvg.svg2png(url=str(LOGO), output_width=size, output_height=size)
    return Image.open(io.BytesIO(png)).convert("RGBA")


def main() -> None:
    icon = render(1024)
    icon.save(ROOT / "Support/AppIcon.icns", sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
    render(256).save(ROOT / "docs/images/logo-256.png")

    logo = LOGO.read_text()
    inner = logo[logo.index(">", logo.index("<svg")) + 1:logo.rindex("</svg>")]
    social = f"""<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="640" viewBox="0 0 1280 640">
  <defs>
    <linearGradient id="page" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#F2F2F7"/><stop offset="1" stop-color="#FFFFFF"/>
    </linearGradient>
  </defs>
  <rect width="1280" height="640" fill="url(#page)"/>
  <svg x="70" y="130" width="380" height="380" viewBox="0 0 1024 1024">{inner}</svg>
  <g font-family="Inter, DejaVu Sans, sans-serif" fill="#1C1C1E">
    <text x="500" y="270" font-size="76" font-weight="700">Reminders MCP</text>
    <text x="502" y="345" font-size="34" fill="#3C3C43">Let AI assistants read and manage</text>
    <text x="502" y="392" font-size="34" fill="#3C3C43">your Apple Reminders, on your Mac.</text>
    <text x="502" y="470" font-size="24" fill="#007AFF" font-weight="600">Local · Private · You choose the lists</text>
  </g>
</svg>"""
    cairosvg.svg2png(bytestring=social.encode(), write_to=str(ROOT / "docs/images/social-preview.png"), output_width=1280, output_height=640)


if __name__ == "__main__":
    main()
