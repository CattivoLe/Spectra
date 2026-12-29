#!/usr/bin/env python3
"""App Store creative assets (iOS 27+): product page header and search results.

Specs (App Store Connect → Creative assets specifications):
  header  21:9  3840x1646
  search   3:2  3840x2560
Built from the 6.9" screenshots in fastlane/screenshots, so run
Tools/screenshots.sh first. Output: fastlane/creative/{ru,en-US}/{header,search}.png
(RGB, no alpha). Needs Pillow.

Usage: python3 Tools/creative_assets.py
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
SHOTS = ROOT / "fastlane" / "screenshots"
OUT = ROOT / "fastlane" / "creative"
FONT = "/System/Library/Fonts/SFNS.ttf"

# Violet and cyan, as in the app icon's radar.
BG = (6, 6, 12)
VIOLET = (124, 77, 255)
CYAN = (60, 224, 230)
WHITE = (245, 245, 250)
MUTED = (160, 162, 178)

# Left, centre, right phone. The centre one is the main story: the check of a hotel room.
SCREENS = ["02-room", "01-hotel", "03-checkup"]

TEXT = {
    "ru": ("Осмотрите номер и свою сеть",
           "Похожее на камеру в Wi-Fi · метки рядом · что исправить дома"),
    "en-US": ("Check your hotel room and your home Wi-Fi",
              "Camera-like devices on Wi-Fi · tags nearby · what to fix at home"),
}


def font(size, weight="Bold"):
    f = ImageFont.truetype(FONT, size)
    f.set_variation_by_name(weight)
    return f


def fit(draw, text, size, weight, max_width):
    """Largest font up to `size` whose line fits in `max_width`, keeping text off the edges."""
    while size > 40:
        f = font(size, weight)
        if draw.textlength(text, font=f) <= max_width:
            return f
        size -= 4
    return font(size, weight)


def glow(size, centre, radius, colour, strength):
    """A soft coloured light, returned as an RGB layer to add on top."""
    layer = Image.new("RGB", size, (0, 0, 0))
    d = ImageDraw.Draw(layer)
    x, y = centre
    c = tuple(int(v * strength) for v in colour)
    d.ellipse((x - radius, y - radius, x + radius, y + radius), fill=c)
    return layer.filter(ImageFilter.GaussianBlur(radius * 0.6))


def add(base, layer):
    from PIL import ImageChops
    return ImageChops.add(base, layer)


def background(size, ring_centre, ring_step):
    w, h = size
    img = Image.new("RGB", size, BG)
    img = add(img, glow(size, (int(w * 0.18), int(h * 0.85)), int(h * 0.55), VIOLET, 0.35))
    img = add(img, glow(size, (int(w * 0.84), int(h * 0.30)), int(h * 0.50), CYAN, 0.22))
    # Radar rings behind the phones, the icon's motif.
    rings = Image.new("RGB", size, (0, 0, 0))
    d = ImageDraw.Draw(rings)
    cx, cy = ring_centre
    for i in range(1, 7):
        r = ring_step * i
        t = i / 6
        colour = tuple(int((VIOLET[k] * t + CYAN[k] * (1 - t)) * (0.55 - 0.06 * i)) for k in range(3))
        d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=colour, width=max(6, ring_step // 40))
    img = add(img, rings.filter(ImageFilter.GaussianBlur(3)))
    img = add(img, rings.filter(ImageFilter.GaussianBlur(28)))
    return img


def phone(shot_path, width):
    """The screenshot in a plain dark bezel; returns an RGBA image."""
    shot = Image.open(shot_path).convert("RGB")
    bezel = int(width * 0.035)
    sw = width - 2 * bezel
    sh = round(shot.height * sw / shot.width)
    shot = shot.resize((sw, sh), Image.LANCZOS)
    h = sh + 2 * bezel
    outer_r = int(width * 0.16)
    inner_r = outer_r - bezel

    body = Image.new("RGBA", (width, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(body)
    d.rounded_rectangle((0, 0, width - 1, h - 1), outer_r, fill=(28, 28, 34, 255),
                        outline=(78, 78, 92, 255), width=max(3, width // 200))
    mask = Image.new("L", (sw, sh), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw - 1, sh - 1), inner_r, fill=255)
    body.paste(shot, (bezel, bezel), mask)
    return body


def place(canvas, ph, x, y, shadow=True):
    """Paste a phone with its centre-top at (x, y), with a soft shadow."""
    left = x - ph.width // 2
    if shadow:
        alpha = ph.getchannel("A")
        sh = Image.new("RGBA", ph.size, (0, 0, 0, 0))
        sh.putalpha(alpha.point(lambda a: int(a * 0.7)))
        pad = 120
        big = Image.new("RGBA", (ph.width + 2 * pad, ph.height + 2 * pad), (0, 0, 0, 0))
        big.paste(sh, (pad, pad))
        big = big.filter(ImageFilter.GaussianBlur(50))
        canvas.alpha_composite(big, (left - pad, y - pad + 40))
    canvas.alpha_composite(ph, (left, y))


def phones(canvas, lang, centre_x, top, width, spread, side_scale=0.86, side_drop=0.10):
    paths = [SHOTS / lang / f"6.9-{name}.png" for name in SCREENS]
    side_w = int(width * side_scale)
    left, mid, right = phone(paths[0], side_w), phone(paths[1], width), phone(paths[2], side_w)
    side_top = top + int(mid.height * side_drop)
    place(canvas, left, centre_x - spread, side_top)
    place(canvas, right, centre_x + spread, side_top)
    place(canvas, mid, centre_x, top)


def header(lang):
    size = (3840, 1646)
    w, h = size
    base = background(size, (w // 2, int(h * 0.62)), 230).convert("RGBA")
    # One idea: the app itself. Phones rise from the bottom edge, kept to the
    # centre third so a narrower crop still shows them.
    phones(base, lang, w // 2, int(h * 0.10), 760, 760)
    return base.convert("RGB")


def search(lang):
    size = (3840, 2560)
    w, h = size
    base = background(size, (w // 2, int(h * 0.80)), 300).convert("RGBA")
    d = ImageDraw.Draw(base)
    title, sub = TEXT[lang]
    tf, sf = fit(d, title, 160, "Bold", w * 0.80), fit(d, sub, 84, "Medium", w * 0.74)
    d.text((w // 2, int(h * 0.12)), title, font=tf, fill=WHITE, anchor="mm")
    d.text((w // 2, int(h * 0.12) + 190), sub, font=sf, fill=MUTED, anchor="mm")
    phones(base, lang, w // 2, int(h * 0.30), 960, 980)
    return base.convert("RGB")


def main():
    for lang in ("ru", "en-US"):
        out = OUT / lang
        out.mkdir(parents=True, exist_ok=True)
        for name, make in (("header", header), ("search", search)):
            img = make(lang)
            img.save(out / f"{name}.png", optimize=True)
            print(out / f"{name}.png", img.size, img.mode)


if __name__ == "__main__":
    main()
