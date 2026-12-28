#!/usr/bin/env python3
"""SermonEdit emblem in the SermonRecord family style: a line-art circle badge with a
cross over a video frame and play button. Writes into Branding/emblem/."""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Branding" / "emblem"
OUT.mkdir(parents=True, exist_ok=True)
NAVY = (31, 43, 69, 255)      # #1F2B45
CREAM = (248, 242, 234, 255)  # #F8F2EA
BLACK = (0, 0, 0, 255); WHITE = (255, 255, 255, 255)
S = 4  # supersample

def emblem(size, disc, ink, ring=True):
    W = size * S
    im = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    c = W / 2
    R = W * 0.5
    # outer thin ring, gap, then filled disc (as in SermonRecord)
    if ring:
        d.ellipse((c - R + W*0.004, c - R + W*0.004, c + R - W*0.004, c + R - W*0.004), outline=disc, width=int(W*0.016))
        r = R * 0.90
    else:
        r = R
    d.ellipse((c - r, c - r, c + r, c + r), fill=disc)
    K = 0.80
    W0 = W
    W = W * K
    oy = W0 * 0.035
    c0 = c
    lw = int(W * 0.040)
    # video frame
    fw, fh = W * 0.46, W * 0.30
    fx0, fy0 = c - fw/2, c - W*0.02 + oy
    d.rounded_rectangle((fx0, fy0, fx0 + fw, fy0 + fh), radius=W*0.045, outline=ink, width=lw)
    # play triangle inside the frame
    tcx, tcy, th = c + W*0.012, fy0 + fh/2, W*0.12
    d.polygon([(tcx - th*0.45, tcy - th/2), (tcx - th*0.45, tcy + th/2), (tcx + th*0.55, tcy)], fill=ink)
    # cross above the frame
    cw = lw
    top, bot = c - W*0.34 + oy, fy0 - W*0.04
    d.rounded_rectangle((c - cw/2, top, c + cw/2, bot), radius=cw/2, fill=ink)
    arm_y = top + (bot - top) * 0.30
    d.rounded_rectangle((c - W*0.075, arm_y - cw/2, c + W*0.075, arm_y + cw/2), radius=cw/2, fill=ink)
    # level bars either side of the cross (matching the SermonRecord rays)
    for side in (-1, 1):
        for i, (dx, h) in enumerate([(0.12, 0.085), (0.19, 0.055)]):
            x = c + side * W * dx
            yb = bot - W*0.005
            d.rounded_rectangle((x - cw/2, yb - W*h, x + cw/2, yb), radius=cw/2, fill=ink)
    return im.resize((size, size), Image.LANCZOS)

def app_icon(size=1024):
    W = size * S
    im = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    m = W * 0.098  # macOS icon grid inset
    d.rounded_rectangle((m, m, W - m, W - m), radius=(W - 2*m) * 0.225, fill=NAVY)
    e = emblem(int(size * 0.64), CREAM, NAVY).resize((int(W*0.64), int(W*0.64)), Image.LANCZOS)
    im.alpha_composite(e, (int((W - e.width) / 2), int((W - e.height) / 2)))
    return im.resize((size, size), Image.LANCZOS)

def main():
    emblem(1200, CREAM, NAVY).save(OUT / "emblem-cream.png")
    emblem(1200, NAVY, CREAM).save(OUT / "emblem-navy.png")
    emblem(1200, BLACK, WHITE).save(OUT / "emblem-black.png")
    emblem(1200, WHITE, BLACK).save(OUT / "emblem-white.png")
    app_icon().save(OUT / "app-icon-emblem.png")
    print("ok")


if __name__ == "__main__":
    main()
