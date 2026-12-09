"""SKY RDP icons, v3: "SKY" is taken unchanged from the official Skysoft wordmark
(https://www.skysoft.com.tr/assets/img/logo-full.png); "RDP" is built from the same letter parts.

Measured in the wordmark (pixels of logo-full.png): capitals 120 tall (rows 11-130), stroke 20,
bars at 0-20 / 50-70 / 100-120 of the cap height, O a 120 circle, S loops 70 tall (radius 35),
K's arm a 45-degree stroke 28 wide horizontally, 11 between letters.
D = stem + O's right half; P = stem + an S-sized loop; R = P + a leg drawn like K's arm.

The wordmark is enlarged by resampling its anti-aliased masks and thresholding them again, so edges
stay sharp; the shapes are the logo's own.

Usage: python make-skyrdp-v3.py <logo-full.png> <out_dir>
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont

RED, INK, WHITE = (255, 32, 43), (11, 14, 20), (255, 255, 255)
S = 4096
CAP, ST, GAP = 120, 20, 11


def gradient(top, bottom):
    img = Image.new("RGB", (1, 256))
    for y in range(256):
        t = y / 255
        img.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return img.resize((S, S), Image.BILINEAR)


def logo_sky_masks(path):
    """(letters, red) masks of 'SKY' cropped from the wordmark, in logo pixels."""
    a = np.array(Image.open(path).convert("RGBA")).astype(np.float32)
    alpha = a[:, :, 3] / 255
    redness = np.clip((a[:, :, 0] - a[:, :, 1]) / 200, 0, 1)  # red ~ 1, black ~ 0
    red = alpha * redness
    black = alpha * (1 - redness)
    # The Y's tick nearly touches the next S ("SOFT"): keep only what lies left of the tick's right edge.
    ys, xs = np.mgrid[0:a.shape[0], 0:a.shape[1]]
    black[xs > np.maximum(391, 397 - (ys - 11))] = 0
    box = (12, 11, 398, 131)  # S, K, Y and its tick; cap top..baseline
    to_img = lambda m: Image.fromarray((m * 255).astype(np.uint8)).crop(box)
    return to_img(black), to_img(red)


def enlarge(mask, k):
    """Resample a mask by k (to supersample size) and re-threshold for crisp edges."""
    w, h = mask.size
    big = mask.resize((round(w * k), round(h * k)), Image.BICUBIC)
    return big.point(lambda v: 255 if v >= 128 else 0)


def rdp_mask(k):
    """'RDP' in logo units (cap 120, stroke 20), drawn at scale k. Returns mask."""
    W = 3 * 120 + 2 * GAP
    m = Image.new("L", (round(W * k) + 2, round(CAP * k) + 2), 0)
    d = ImageDraw.Draw(m)
    R = lambda x0, y0, x1, y1: d.rectangle([x0 * k, y0 * k, x1 * k + 2, y1 * k - 1], fill=255)

    def half_ring(cx, cy, ro, ri):
        # ring = outer disc minus inner disc, kept right of the centre; merged with what is drawn
        ring = Image.new("L", m.size, 0)
        rd = ImageDraw.Draw(ring)
        rd.ellipse([(cx - ro) * k, (cy - ro) * k, (cx + ro) * k, (cy + ro) * k], fill=255)
        rd.ellipse([(cx - ri) * k, (cy - ri) * k, (cx + ri) * k, (cy + ri) * k], fill=0)
        rd.rectangle([0, 0, cx * k - 1, m.size[1]], fill=0)
        m.paste(255, (0, 0), ring)

    def p_shape(x):
        R(x, 0, x + ST, CAP)                    # stem
        R(x, 0, x + 85, ST)                     # top bar
        R(x, 50, x + 85, 70)                    # bowl's lower bar (the middle bar)
        half_ring(x + 85, 35, 35, 15)           # S-sized loop

    # R
    x = 0
    p_shape(x)
    leg = [(x + 42, 50 + 20), (x + 70, 50 + 20), (x + 120, CAP), (x + 92, CAP)]
    # extend the leg up into the bar so it joins cleanly
    leg = [(x + 22, 50), (x + 50, 50)] + leg[2:]
    d.polygon([(px * k, py * k) for px, py in leg], fill=255)
    # D
    x = 120 + GAP
    R(x, 0, x + ST, CAP)
    R(x, 0, x + 60, ST)
    R(x, CAP - ST, x + 60, CAP)
    half_ring(x + 60, 60, 60, 40)
    # P
    p_shape(2 * (120 + GAP))
    return m


def paste_mask(img, mask, col, x, y):
    layer = Image.new("RGB", mask.size, col)
    img.paste(layer, (round(x), round(y)), mask)


def icon(bg, letters, y_col, rdp_col, width=640, line_gap=48):
    img = bg.copy() if isinstance(bg, Image.Image) else Image.new("RGB", (S, S), bg)
    k = width / 386 * S / 1024                     # supersample px per logo px
    black, red = logo_sky_masks(LOGO)
    bm, rm = enlarge(black, k), enlarge(red, k)
    rdp = rdp_mask(k)
    total_h = (CAP + line_gap + CAP) * k
    top = (S - total_h) / 2
    x_sky = (S - bm.size[0]) / 2
    paste_mask(img, bm, letters, x_sky, top)
    paste_mask(img, rm, y_col, x_sky, top)
    paste_mask(img, rdp, rdp_col, (S - rdp.size[0]) / 2, top + (CAP + line_gap) * k)
    return img.resize((1024, 1024), Image.LANCZOS)


def ios_mask(img, size):
    small = img.resize((size, size), Image.LANCZOS)
    m = Image.new("L", (size * 4, size * 4), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size * 4 - 1, size * 4 - 1], radius=0.2237 * size * 4, fill=255)
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(small, mask=m.resize((size, size), Image.LANCZOS))
    return out


def main(out):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    night = gradient((30, 36, 50), INK)
    light = gradient(WHITE, (238, 240, 244))
    redg = gradient((255, 77, 85), (196, 15, 25))
    icons = {
        "10-logo-koyu": icon(night, WHITE, RED, WHITE),
        "11-logo-acik": icon(light, INK, RED, INK),
        "12-logo-koyu-kirmizi-rdp": icon(night, WHITE, RED, RED),
        "13-logo-kirmizi": icon(redg, WHITE, INK, WHITE),
    }
    for k, img in icons.items():
        img.save(out / f"skyrdp-{k}-1024.png")

    W, H = len(icons) * 300 + 20, 2 * 300
    prev = Image.new("RGB", (W, H), (242, 242, 247))
    d = ImageDraw.Draw(prev)
    d.rectangle([0, H // 2, W, H], fill=(28, 28, 30))
    lab = ImageFont.truetype("C:/Windows/Fonts/bahnschrift.ttf", 18)
    for col, (k, img) in enumerate(icons.items()):
        x = 20 + col * 300
        for row in (0, 1):
            y = row * 300 + 20
            big = ios_mask(img, 180)
            prev.paste(big, (x, y), big)
            for i, sz in enumerate((76, 60)):
                ic = ios_mask(img, sz)
                prev.paste(ic, (x + 195, y + i * 95), ic)
            d.text((x, y + 200), k, font=lab, fill=(60, 60, 67) if row == 0 else (235, 235, 245))
    prev.save(out / "preview-v3.png")


if __name__ == "__main__":
    LOGO = sys.argv[1]
    main(sys.argv[2] if len(sys.argv) > 2 else "skyrdp")
