#!/usr/bin/env python3
"""Logo lockups for the brand package: icon + "SermonEdit" wordmark (Inter Bold).
Writes Branding/logo-horizontal-dark.png, logo-horizontal-transparent.png (for dark backgrounds),
logo-horizontal-on-light.png, logo-stacked-dark.png."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Branding"
OUT.mkdir(exist_ok=True)
icon = Image.open(ROOT / "Resources/AppIcon.png").convert("RGBA")
bold = "/usr/share/fonts/opentype/inter/Inter-Bold.otf"
semi = "/usr/share/fonts/opentype/inter/Inter-SemiBold.otf"
BG = (18, 19, 23, 255)
TEXT = (236, 236, 238, 255)
AMBER = (246, 164, 92, 255)

def glow(size, center, radius, color):
    g = Image.new("RGBA", size, (0, 0, 0, 0))
    d = ImageDraw.Draw(g)
    x, y = center
    d.ellipse((x - radius, y - radius, x + radius, y + radius), fill=color)
    return g.filter(ImageFilter.GaussianBlur(radius * 0.6))

def horizontal(bg, text=TEXT):
    W, H = 2400, 800
    img = Image.new("RGBA", (W, H), bg or (0, 0, 0, 0))
    if bg:
        img.alpha_composite(glow((W, H), (430, 420), 300, (246, 164, 92, 60)))
    ic = icon.resize((560, 560), Image.LANCZOS)
    img.alpha_composite(ic, (150, 120))
    d = ImageDraw.Draw(img)
    f = ImageFont.truetype(bold, 250)
    d.text((780, 400), "Sermon", font=f, fill=text, anchor="lm")
    w = d.textlength("Sermon", font=f)
    d.text((780 + w, 400), "Edit", font=f, fill=AMBER, anchor="lm")
    return img

def stacked():
    W, H = 1600, 1600
    img = Image.new("RGBA", (W, H), BG)
    img.alpha_composite(glow((W, H), (800, 640), 380, (246, 164, 92, 55)))
    ic = icon.resize((760, 760), Image.LANCZOS)
    img.alpha_composite(ic, ((W - 760) // 2, 230))
    d = ImageDraw.Draw(img)
    f = ImageFont.truetype(bold, 190)
    total = d.textlength("SermonEdit", font=f)
    x = (W - total) / 2
    d.text((x, 1170), "Sermon", font=f, fill=TEXT, anchor="lm")
    d.text((x + d.textlength("Sermon", font=f), 1170), "Edit", font=f, fill=AMBER, anchor="lm")
    t = ImageFont.truetype(semi, 64)
    d.text((W / 2, 1340), "Polish every sermon.", font=t, fill=(236, 236, 238, 150), anchor="mm")
    return img

horizontal(BG).convert("RGB").save(OUT / "logo-horizontal-dark.png")
horizontal(None).save(OUT / "logo-horizontal-transparent.png")
horizontal(None, text=(18, 19, 23, 255)).save(OUT / "logo-horizontal-on-light.png")
stacked().convert("RGB").save(OUT / "logo-stacked-dark.png")
print("ok")
