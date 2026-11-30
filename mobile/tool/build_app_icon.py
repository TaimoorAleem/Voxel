"""Renders Voxel's Android launcher icons, matching the title screen.

Neon "voxel" over a cluster of glowing wireframe voxels on a deep IBM blue
glow. Writes legacy square icons (mipmap-*/ic_launcher.png) and adaptive icon
layers (ic_launcher_background.png / ic_launcher_foreground.png +
mipmap-anydpi-v26/ic_launcher.xml) into android/app/src/main/res.

Usage (from mobile/): python tool/build_app_icon.py
"""

import math
import os
import random

from PIL import Image, ImageDraw, ImageFilter, ImageFont

RES = os.path.join("android", "app", "src", "main", "res")
FONT = r"C:\Windows\Fonts\segoeuib.ttf"

BG_EDGE = (3, 6, 13)
BG_MID = (0, 17, 65)  # Carbon Blue 100
BG_GLOW = (0, 67, 206)  # Carbon Blue 70
BLUE_40 = (120, 169, 255)
CYAN_30 = (130, 207, 255)
IBM_BLUE = (15, 98, 254)

# Legacy icon px and adaptive layer px (108 dp) per density.
DENSITIES = {
    "mdpi": (48, 108),
    "hdpi": (72, 162),
    "xhdpi": (96, 216),
    "xxhdpi": (144, 324),
    "xxxhdpi": (192, 432),
}
MASTER = 1728  # 4x the largest adaptive layer


def lerp(a, b, t):
    return tuple(int(round(x + (y - x) * t)) for x, y in zip(a, b))


def background(size):
    """Black edges fading to a deep blue glow in the centre."""
    img = Image.new("RGB", (size, size), BG_EDGE)
    px = img.load()
    c = (size - 1) / 2
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - c, y - c) / (size * 0.62)
            if d < 0.45:
                col = lerp(BG_GLOW, BG_MID, d / 0.45)
            elif d < 1:
                col = lerp(BG_MID, BG_EDGE, (d - 0.45) / 0.55)
            else:
                col = BG_EDGE
            px[x, y] = col
    return img


def cluster_cells():
    rnd = random.Random(7)
    cells = []
    for y in range(-3, 4):
        half = 3 - abs(y)
        for x in range(-half, half + 1):
            for z in (0, 1):
                if z == 1 and rnd.random() < 0.35:
                    continue
                cells.append((x, y, z - 0.5))
    return cells


CUBE_EDGES = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6),
              (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]


def foreground(size, content=0.62):
    """Transparent layer: voxel cluster and neon wordmark, kept inside the
    central [content] fraction (the adaptive icon safe zone is ~66%)."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    lines = ImageDraw.Draw(layer)
    glow_d = ImageDraw.Draw(glow)

    yaw, pitch = math.radians(32), math.radians(-24)
    cy, sy, cp, sp = math.cos(yaw), math.sin(yaw), math.cos(pitch), math.sin(pitch)
    scale = size * content / 8.6
    centre = size / 2

    def project(x, y, z):
        x1 = x * cy + z * sy
        z1 = -x * sy + z * cy
        y2 = y * cp - z1 * sp
        z2 = y * sp + z1 * cp
        return centre + x1 * scale, centre - y2 * scale, z2

    cells = sorted(cluster_cells(), key=lambda c: -project(*c)[2])
    w = max(1, round(size / 300))
    rnd = random.Random(3)
    for (vx, vy, vz) in cells:
        corners = [project(vx + dx, vy + dy, vz + dz)
                   for dx in (-0.5, 0.5) for dy in (-0.5, 0.5) for dz in (-0.5, 0.5)]
        near = max(0.25, min(1.0, 1 - (project(vx, vy, vz)[2] + 6) / 12))
        face = [corners[i][:2] for i in (1, 3, 7, 5)]
        lines.polygon(face, fill=IBM_BLUE + (int(18 * near),))
        for a, b in CUBE_EDGES:
            pa, pb = corners[a][:2], corners[b][:2]
            glow_d.line([pa, pb], fill=CYAN_30 + (int(110 * near),), width=w * 5)
            lines.line([pa, pb], fill=BLUE_40 + (int(200 * near),), width=w)
        for i in rnd.sample(range(8), 2):
            x, y, _ = corners[i]
            r = w * 3.2
            glow_d.ellipse([x - r * 3, y - r * 3, x + r * 3, y + r * 3],
                           fill=CYAN_30 + (int(120 * near),))
            lines.ellipse([x - r, y - r, x + r, y + r], fill=(255, 255, 255, int(230 * near)))

    # Neon wordmark across the cluster.
    font = ImageFont.truetype(FONT, int(size * 0.2))
    text = "voxel"
    box = lines.textbbox((0, 0), text, font=font)
    tw, th = box[2] - box[0], box[3] - box[1]
    max_w = size * content
    if tw > max_w:
        font = ImageFont.truetype(FONT, int(size * 0.2 * max_w / tw))
        box = lines.textbbox((0, 0), text, font=font)
        tw, th = box[2] - box[0], box[3] - box[1]
    tx, ty = centre - tw / 2 - box[0], centre - th / 2 - box[1]
    stroke = max(2, int(size * 0.012))
    glow_d.text((tx, ty), text, font=font, fill=CYAN_30 + (255,),
                stroke_width=stroke * 4, stroke_fill=BLUE_40 + (255,))
    # A dark band behind the word keeps it readable over the cubes.
    band = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(band).rounded_rectangle(
        [tx + box[0] - size * 0.04, ty + box[1] - size * 0.025,
         tx + box[2] + size * 0.04, ty + box[3] + size * 0.025],
        radius=size * 0.04, fill=(0, 10, 40, 150))
    band = band.filter(ImageFilter.GaussianBlur(size * 0.02))

    glow = glow.filter(ImageFilter.GaussianBlur(size * 0.018))
    out = Image.alpha_composite(Image.new("RGBA", (size, size), (0, 0, 0, 0)), glow)
    out = Image.alpha_composite(out, layer)
    out = Image.alpha_composite(out, band)
    word = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    wd = ImageDraw.Draw(word)
    wglow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(wglow).text((tx, ty), text, font=font, fill=CYAN_30 + (255,),
                               stroke_width=stroke * 3, stroke_fill=CYAN_30 + (255,))
    wglow = wglow.filter(ImageFilter.GaussianBlur(size * 0.012))
    wd.text((tx, ty), text, font=font, fill=(255, 255, 255, 245),
            stroke_width=stroke, stroke_fill=CYAN_30 + (255,))
    out = Image.alpha_composite(out, wglow)
    out = Image.alpha_composite(out, word)
    return out


def main():
    bg = background(MASTER // 4).resize((MASTER, MASTER), Image.BICUBIC)
    fg_adaptive = foreground(MASTER, content=0.6)
    fg_legacy = foreground(MASTER, content=0.82)
    legacy = Image.alpha_composite(bg.convert("RGBA"), fg_legacy).convert("RGB")
    for name, (legacy_px, layer_px) in DENSITIES.items():
        folder = os.path.join(RES, f"mipmap-{name}")
        os.makedirs(folder, exist_ok=True)
        legacy.resize((legacy_px, legacy_px), Image.LANCZOS).save(
            os.path.join(folder, "ic_launcher.png"), optimize=True)
        bg.resize((layer_px, layer_px), Image.LANCZOS).save(
            os.path.join(folder, "ic_launcher_background.png"), optimize=True)
        fg_adaptive.resize((layer_px, layer_px), Image.LANCZOS).save(
            os.path.join(folder, "ic_launcher_foreground.png"), optimize=True)
    anydpi = os.path.join(RES, "mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, "ic_launcher.xml"), "w", encoding="utf-8", newline="\n") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <background android:drawable="@mipmap/ic_launcher_background" />\n'
            '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
            '</adaptive-icon>\n')
    # A preview for review.
    preview = Image.new("RGB", (900, 320), (40, 40, 40))
    preview.paste(legacy.resize((256, 256), Image.LANCZOS), (24, 32))
    circ = Image.alpha_composite(bg.convert("RGBA"), fg_adaptive).resize((256, 256), Image.LANCZOS)
    mask = Image.new("L", (256, 256), 0)
    ImageDraw.Draw(mask).ellipse([0, 0, 255, 255], fill=255)
    preview.paste(circ, (320, 32), mask)
    preview.paste(legacy.resize((96, 96), Image.LANCZOS), (620, 112))
    preview.paste(legacy.resize((48, 48), Image.LANCZOS), (760, 136))
    preview.save(os.environ.get("ICON_PREVIEW", "icon_preview.png"))
    print("icons written")


if __name__ == "__main__":
    main()
