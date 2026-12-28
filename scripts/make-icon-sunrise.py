#!/usr/bin/env python3
"""Draws the SermonEdit app icon and writes Resources/AppIcon.icns (+ a 1024 PNG).

Retired: the original sunrise icon, kept for reference. scripts/make-icon.py now
draws the navy emblem icon that matches the SermonRecord family.

Design: macOS-style rounded square in deep navy. Inside, a video frame showing a
warm "graded" sunrise gradient with a play button, above a row of audio
waveform bars, i.e. picture + sound.

Requires Pillow and numpy:  python3 scripts/make-icon.py
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

S = 2048                      # draw at 2x, downsample to 1024 for smooth edges
ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "Resources"


def px(v):                    # design units are on a 1024 grid
    return int(round(v * S / 1024))


def vgradient(w, h, top, bottom):
    t = np.linspace(0, 1, h)[:, None, None]
    top, bottom = np.array(top, float), np.array(bottom, float)
    rows = top + (bottom - top) * t
    arr = np.repeat(rows, w, axis=1)
    return Image.fromarray(arr.clip(0, 255).astype(np.uint8), "RGBA")


def multi_gradient(w, h, stops):
    """Vertical gradient through several (position, rgba) stops."""
    t = np.linspace(0, 1, h)
    out = np.zeros((h, 4))
    for c in range(4):
        out[:, c] = np.interp(t, [p for p, _ in stops], [col[c] for _, col in stops])
    arr = np.repeat(out[:, None, :], w, axis=1)
    return Image.fromarray(arr.clip(0, 255).astype(np.uint8), "RGBA")


def rounded_mask(size, box, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle(box, radius=radius, fill=255)
    return m


def paste_with_mask(base, layer, mask):
    """Composite `layer` onto `base`, limiting it to `mask` (keeps layer alpha)."""
    a = ImageChops.multiply(layer.getchannel("A"), mask)
    layer = layer.copy()
    layer.putalpha(a)
    base.alpha_composite(layer)


def main():
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    # Body: Apple's icon grid puts an 824-pt rounded square on a 1024 canvas.
    body = (px(100), px(100), px(924), px(924))
    radius = px(185)

    # Soft drop shadow
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        (body[0], body[1] + px(12), body[2], body[3] + px(12)), radius=radius, fill=(0, 0, 0, 120))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(px(18))))

    body_mask = rounded_mask((S, S), body, radius)
    paste_with_mask(canvas, vgradient(S, S, (34, 46, 84, 255), (11, 16, 36, 255)), body_mask)

    # Subtle top sheen
    sheen = multi_gradient(S, S, [
        (0.0, (255, 255, 255, 40)),
        (body[1] / S, (255, 255, 255, 40)),
        (px(560) / S, (255, 255, 255, 0)),
        (1.0, (255, 255, 255, 0)),
    ])
    paste_with_mask(canvas, sheen, body_mask)

    # Video frame with a warm, graded "sunrise" image
    frame = (px(196), px(222), px(828), px(606))
    frame_r = px(54)
    frame_mask = rounded_mask((S, S), frame, frame_r)
    picture = multi_gradient(S, S, [
        (frame[1] / S, (255, 214, 140, 255)),
        ((frame[1] + px(150)) / S, (247, 148, 88, 255)),
        ((frame[1] + px(270)) / S, (196, 92, 104, 255)),
        (frame[3] / S, (70, 68, 128, 255)),
    ])
    paste_with_mask(canvas, picture, frame_mask)

    # Sun glow
    # (blur only the alpha so the edge doesn't pick up dark fringes)
    cx, cy, r = px(512), px(478), px(150)
    glow_alpha = Image.new("L", (S, S), 0)
    ImageDraw.Draw(glow_alpha).ellipse((cx - r, cy - r, cx + r, cy + r), fill=150)
    glow = Image.new("RGBA", (S, S), (255, 236, 190, 255))
    glow.putalpha(glow_alpha.filter(ImageFilter.GaussianBlur(px(46))))
    paste_with_mask(canvas, glow, frame_mask)

    # Horizon / hills silhouette for a "real footage" feel
    hills = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    hd = ImageDraw.Draw(hills)
    hd.ellipse((px(90), px(520), px(600), px(800)), fill=(52, 44, 96, 235))
    hd.ellipse((px(430), px(540), px(960), px(820)), fill=(40, 34, 80, 245))
    paste_with_mask(canvas, hills, frame_mask)

    # Thin bright frame edge
    edge = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle(frame, radius=frame_r, outline=(255, 255, 255, 70), width=px(5))
    canvas.alpha_composite(edge)

    # Play button: frosted circle + white triangle
    pcx, pcy, pr = px(512), px(414), px(92)
    disc = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(disc).ellipse((pcx - pr, pcy - pr, pcx + pr, pcy + pr), fill=(255, 255, 255, 70))
    canvas.alpha_composite(disc)
    ring = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(ring).ellipse((pcx - pr, pcy - pr, pcx + pr, pcy + pr), outline=(255, 255, 255, 200), width=px(6))
    canvas.alpha_composite(ring)
    tri = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    t = px(46)
    ImageDraw.Draw(tri).polygon(
        [(pcx - t * 0.62, pcy - t), (pcx - t * 0.62, pcy + t), (pcx + t * 1.0, pcy)], fill=(255, 255, 255, 255))
    canvas.alpha_composite(tri)

    # Audio waveform bars (gold to white), centred on a line
    heights = [34, 62, 108, 76, 140, 96, 168, 118, 150, 84, 120, 64, 92, 44, 26]
    bar_w, gap = px(24), px(15)
    total = len(heights) * bar_w + (len(heights) - 1) * gap
    x0 = (S - total) // 2
    mid = px(752)
    bars = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bd = ImageDraw.Draw(bars)
    for i, h in enumerate(heights):
        hh = px(h) // 2
        x = x0 + i * (bar_w + gap)
        bd.rounded_rectangle((x, mid - hh, x + bar_w, mid + hh), radius=bar_w // 2, fill=(255, 255, 255, 255))
    bar_color = vgradient(S, px(180), (255, 236, 196, 255), (255, 160, 90, 255))
    tint = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    tint.paste(bar_color, (0, mid - px(90)))
    paste_with_mask(canvas, tint, bars.getchannel("A"))

    icon = canvas.resize((1024, 1024), Image.LANCZOS)
    OUT_DIR.mkdir(exist_ok=True)
    icon.save(OUT_DIR / "AppIcon.png")
    icon.save(OUT_DIR / "AppIcon.icns",
              sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
    print("wrote", OUT_DIR / "AppIcon.png", "and", OUT_DIR / "AppIcon.icns")


if __name__ == "__main__":
    main()
