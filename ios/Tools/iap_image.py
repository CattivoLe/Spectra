#!/usr/bin/env python3
"""The promotional image of the Spectra Pro purchase (App Store Connect → the
purchase → Image): 1024x1024, RGB, no alpha, 72 dpi, no rounded corners. The
radar is the app icon itself, enlarged and reframed, plus the word PRO, which
reads the same in both languages.

The App Store frames the image and, outside the product page, puts the app icon
over its lower left corner, so nothing important goes there.

Usage: python3 Tools/iap_image.py [--all DIR]
Output: fastlane/iap/promo-1024.png; --all writes every layout to DIR instead.
"""
import random
import sys
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont
from creative_assets import CYAN, ROOT, VIOLET, add, glow

ICON = ROOT / "Editions" / "Store" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"
OUT = ROOT / "fastlane" / "iap" / "promo-1024.png"
FONT = "/System/Library/Fonts/SFNSRounded.ttf"

K = 2             # drawn at twice the size, then reduced
S = 1024 * K
BLACK = (0, 0, 0)
INK = (8, 8, 18)
# Letter colours, left to right and top to bottom, lighter than the icon's own.
ICE = (226, 255, 255)
LILAC = (186, 160, 255)
AQUA = (110, 236, 246)


def icon_window(scale, centre):
    """The icon enlarged by `scale` with its radar's centre at `centre`; what
    falls outside the icon continues in its near-black background."""
    side = round(1024 * K * scale)
    icon = Image.open(ICON).convert("RGB").resize((side, side), Image.LANCZOS)
    canvas = Image.new("RGB", (S, S), icon.getpixel((4, 4)))
    canvas.paste(icon, (round(centre[0] * K - side / 2), round(centre[1] * K - side / 2)))
    return canvas


def ramp(box, start, end, vertical=False):
    """A full-canvas gradient that runs from `start` to `end` across `box`."""
    x0, y0, x1, y1 = box
    r = Image.linear_gradient("L")                      # black on top, white below
    if not vertical:
        r = r.rotate(90)
    layer = Image.new("L", (S, S), 0)
    layer.paste(r.resize((x1 - x0, y1 - y0)), (x0, y0))
    if vertical:
        layer.paste(255, (0, y1, S, S))
    else:
        layer.paste(255, (x1, 0, S, S))
    return Image.composite(Image.new("RGB", (S, S), end), Image.new("RGB", (S, S), start), layer)


def word_mask(text, cap, centre, tracking=0.0):
    """A mask with `text` in heavy rounded type, `cap` tall, optically centred."""
    f = ImageFont.truetype(FONT, 400)
    f.set_variation_by_name("Heavy")
    h = f.getbbox("P", anchor="ls")
    f = ImageFont.truetype(FONT, round(400 * cap * K / -h[1]))
    f.set_variation_by_name("Heavy")
    gap = tracking * cap * K
    boxes = [f.getbbox(c, anchor="ls") for c in text]
    width = sum(b[2] - b[0] for b in boxes) + gap * (len(text) - 1)
    x, base = centre[0] * K - width / 2, (centre[1] + cap / 2) * K
    mask = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(mask)
    for c, b in zip(text, boxes):
        d.text((x - b[0], base), c, font=f, fill=255, anchor="ls")
        x += b[2] - b[0] + gap
    return mask


def lit(img, mask, fill, halo, shadow=0.85, spread=26):
    """Draw `fill` through `mask` with a dark bed under it and a coloured light around."""
    bed = mask.filter(ImageFilter.GaussianBlur(spread * K)).point(lambda a: min(255, int(a * 1.5 * shadow)))
    img = Image.composite(Image.new("RGB", (S, S), INK), img, bed)
    light = Image.composite(halo, Image.new("RGB", (S, S), BLACK), mask)
    for r, strength in ((30, .55), (9, .45)):
        img = add(img, light.filter(ImageFilter.GaussianBlur(r * K)).point(lambda v, s=strength: int(v * s)))
    out = img.copy()
    out.paste(fill, (0, 0), mask)
    return out


def finish(img):
    """Reduce and add a faint fixed grain: it hides the banding of the enlarged glows."""
    img = img.resize((1024, 1024), Image.LANCZOS)
    rng = random.Random(1)
    grain = Image.frombytes("L", img.size, bytes(128 + round(rng.gauss(0, 1.2)) for _ in range(1024 * 1024)))
    return ImageChops.add(img, Image.merge("RGB", [grain] * 3), offset=-128)


def sunrise():
    """PRO above, the radar rising under it and leaving the frame at the bottom."""
    img = icon_window(1.46, (486, 800))
    mask = word_mask("PRO", 232, (512, 206), .11)
    box = mask.getbbox()
    return lit(img, mask, ramp(box, ICE, LILAC), ramp(box, CYAN, VIOLET))


def badge():
    """The radar up close and a PRO plate in the lower right."""
    img = icon_window(1.34, (456, 440))
    x0, y0, x1, y1 = [v * K for v in (404, 690, 954, 940)]
    plate = Image.new("L", (S, S), 0)
    ImageDraw.Draw(plate).rounded_rectangle((x0, y0, x1, y1), 78 * K, fill=255)
    img = lit(img, plate, ramp((x0, y0, x1, y1), AQUA, (142, 104, 255)), ramp((x0, y0, x1, y1), CYAN, VIOLET), shadow=.6)
    word = word_mask("PRO", 146, (679, 815), .12)
    img.paste(INK, (0, 0), word)
    return img


def wordmark():
    """PRO whose O is the radar."""
    cx, cy, scale = 690, 512, .77
    radar = icon_window(scale, (cx, cy))
    # Beyond the third ring keep only what lies to the right, the side the squares fly to.
    r = 181 * scale * K
    keep = Image.new("L", (S, S), 0)
    keep.paste(255, (int((cx + 40) * K), 0, S, S))
    keep = keep.filter(ImageFilter.GaussianBlur(45 * K))
    ImageDraw.Draw(keep).ellipse((cx * K - r, cy * K - r, cx * K + r, cy * K + r), fill=255)
    img = Image.new("RGB", (S, S), (3, 3, 8))
    img = add(img, glow((S, S), (int(S * .24), int(S * .70)), int(S * .32), VIOLET, .34))
    img = add(img, glow((S, S), (int(S * .80), int(S * .34)), int(S * .30), CYAN, .16))
    img = add(img, Image.composite(radar, Image.new("RGB", (S, S), BLACK), keep.filter(ImageFilter.GaussianBlur(4 * K))))
    mask = word_mask("PR", 254, (292, cy), .11)
    box = mask.getbbox()
    return lit(img, mask, ramp(box, ICE, LILAC, True), ramp(box, CYAN, VIOLET, True))


LAYOUTS = {"sunrise": sunrise, "badge": badge, "wordmark": wordmark}
CHOSEN = "sunrise"


def main():
    if "--all" in sys.argv:
        folder = Path(sys.argv[sys.argv.index("--all") + 1])
        jobs = {folder / f"promo-{name}.png": draw for name, draw in LAYOUTS.items()}
    else:
        jobs = {OUT: LAYOUTS[CHOSEN]}
    for path, draw in jobs.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        finish(draw()).save(path, optimize=True, dpi=(72, 72))
        print(path)


if __name__ == "__main__":
    main()
