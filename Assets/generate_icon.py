#!/usr/bin/env python3
"""Generate MailPulse macOS app icon, asset catalog, .icns, preview, and DMG background."""

import json
import math
import os
import shutil
import subprocess
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
ASSETS_DIR = ROOT / "Assets"
XCASSETS_DIR = ROOT / "App" / "Assets.xcassets"
APPICONSET_DIR = XCASSETS_DIR / "AppIcon.appiconset"
ACCENT_DIR = XCASSETS_DIR / "AccentColor.colorset"


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def lerp_color(c1: tuple[int, int, int], c2: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    return (
        int(round(lerp(c1[0], c2[0], t))),
        int(round(lerp(c1[1], c2[1], t))),
        int(round(lerp(c1[2], c2[2], t))),
    )


def squircle_mask(size: int, box: tuple[int, int, int, int], radius: int) -> Image.Image:
    """Create a smooth macOS-style superellipse/rounded-rect mask."""
    mask = Image.new("L", (size, size), 0)
    draw = ImageDraw.Draw(mask)
    x0, y0, x1, y1 = box
    w = x1 - x0
    h = y1 - y0
    cx = (x0 + x1) / 2.0
    cy = (y0 + y1) / 2.0
    rx = w / 2.0
    ry = h / 2.0
    # Superellipse exponent n=4.6 closely approximates Apple's continuous squircle
    n = 4.6
    pts = []
    steps = 720
    for i in range(steps):
        theta = (2.0 * math.pi * i) / steps
        ct = math.cos(theta)
        st = math.sin(theta)
        x = cx + rx * (abs(ct) ** (2.0 / n)) * (1 if ct >= 0 else -1)
        y = cy + ry * (abs(st) ** (2.0 / n)) * (1 if st >= 0 else -1)
        pts.append((x, y))
    draw.polygon(pts, fill=255)
    return mask


def render_master_icon() -> Image.Image:
    """Render 2048x2048 supersampled master icon and downsample to 1024x1024."""
    S = 2048
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    # Standard macOS Big Sur+ icon inset (~9.7% each side -> 824px inside 1024px)
    pad = 196
    box = (pad, pad, S - pad, S - pad)
    mask = squircle_mask(S, box, radius=380)

    # Drop shadow beneath squircle
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow_alpha = mask.point(lambda p: int(p * 0.36))
    shadow_layer = Image.new("RGBA", (S, S), (12, 16, 48, 255))
    shadow_layer.putalpha(shadow_alpha)
    shadow.paste(shadow_layer, (0, 26))
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=38))
    canvas = Image.alpha_composite(canvas, shadow)

    # Deep indigo-to-cobalt diagonal gradient background
    bg = Image.new("RGBA", (S, S), (0, 0, 0, 255))
    bg_px = bg.load()
    c_tl = (26, 23, 92)     # deep indigo
    c_mid = (36, 62, 168)   # rich royal cobalt
    c_br = (32, 118, 224)   # luminous cobalt blue

    for y in range(pad, S - pad):
        ty = (y - pad) / float(S - 2 * pad)
        for x in range(pad, S - pad):
            tx = (x - pad) / float(S - 2 * pad)
            t = max(0.0, min(1.0, 0.55 * ty + 0.45 * tx))
            if t < 0.52:
                r, g, b = lerp_color(c_tl, c_mid, t / 0.52)
            else:
                r, g, b = lerp_color(c_mid, c_br, (t - 0.52) / 0.48)
            bg_px[x, y] = (r, g, b, 255)

    # Subtle radial glow behind center emblem
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow)
    gdraw.ellipse((440, 320, 1640, 1480), fill=(98, 165, 255, 72))
    gdraw.ellipse((1060, 260, 1780, 960), fill=(255, 138, 102, 40))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=140))
    bg = Image.alpha_composite(bg, glow)

    # Subtle top inner rim highlight
    rim = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim)
    rdraw.rounded_rectangle((pad + 6, pad + 6, S - pad - 6, S - pad - 6), radius=360, outline=(255, 255, 255, 42), width=6)
    bg = Image.alpha_composite(bg, rim)

    # Apply squircle mask to background
    bg_masked = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bg_masked.paste(bg, (0, 0), mask)
    canvas = Image.alpha_composite(canvas, bg_masked)

    # --- Foreground Artwork: Luminous Envelope + Rising Pulse/Calendar Card ---
    art = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    adraw = ImageDraw.Draw(art)

    # 1) Rising calendar / pulse card emerging from inside the envelope
    card_x0, card_y0, card_x1, card_y1 = 560, 460, 1488, 1180
    # Card drop shadow
    cshadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    cdraw = ImageDraw.Draw(cshadow)
    cdraw.rounded_rectangle((card_x0, card_y0 + 18, card_x1, card_y1 + 18), radius=72, fill=(10, 18, 64, 95))
    cshadow = cshadow.filter(ImageFilter.GaussianBlur(radius=28))
    art = Image.alpha_composite(art, cshadow)

    adraw = ImageDraw.Draw(art)
    # Frosted luminous card body
    adraw.rounded_rectangle((card_x0, card_y0, card_x1, card_y1), radius=72, fill=(244, 248, 255, 248))
    # Subtle top bar on calendar card
    adraw.rounded_rectangle((card_x0 + 54, card_y0 + 52, card_x0 + 380, card_y0 + 96), radius=22, fill=(52, 92, 206, 220))
    adraw.rounded_rectangle((card_x0 + 54, card_y0 + 124, card_x0 + 270, card_y0 + 154), radius=15, fill=(140, 166, 224, 180))

    # Coral-amber live pulse accent dot (top-right of card)
    dot_cx, dot_cy, dot_r = card_x1 - 110, card_y0 + 102, 50
    adraw.ellipse((dot_cx - dot_r - 22, dot_cy - dot_r - 22, dot_cx + dot_r + 22, dot_cy + dot_r + 22), fill=(255, 118, 72, 65))
    adraw.ellipse((dot_cx - dot_r, dot_cy - dot_r, dot_cx + dot_r, dot_cy + dot_r), fill=(255, 108, 62, 255))
    adraw.ellipse((dot_cx - 18, dot_cy - 18, dot_cx + 18, dot_cy + 18), fill=(255, 205, 150, 235))

    # Rising pulse / timeline spark across the card
    spark_pts = [
        (card_x0 + 90, card_y0 + 365),
        (card_x0 + 250, card_y0 + 365),
        (card_x0 + 335, card_y0 + 255),
        (card_x0 + 425, card_y0 + 435),
        (card_x0 + 525, card_y0 + 205),
        (card_x0 + 620, card_y0 + 335),
        (card_x1 - 95, card_y0 + 290),
    ]
    # Soft glow behind pulse spark
    spark_glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sgdraw = ImageDraw.Draw(spark_glow)
    sgdraw.line(spark_pts, fill=(255, 116, 68, 120), width=42, joint="curve")
    spark_glow = spark_glow.filter(ImageFilter.GaussianBlur(radius=16))
    art = Image.alpha_composite(art, spark_glow)

    adraw = ImageDraw.Draw(art)
    adraw.line(spark_pts, fill=(44, 88, 214, 255), width=28, joint="curve")
    # Highlight spark end node in coral-amber
    ex, ey = spark_pts[-1]
    adraw.ellipse((ex - 26, ey - 26, ex + 26, ey + 26), fill=(255, 108, 62, 255))
    # Timeline node dots
    for px, py in [spark_pts[2], spark_pts[4]]:
        adraw.ellipse((px - 18, py - 18, px + 18, py + 18), fill=(255, 255, 255, 255), outline=(44, 88, 214, 255), width=10)

    # 2) Crisp white envelope base in front
    env_x0, env_y0, env_x1, env_y1 = 416, 800, 1632, 1592
    # Shadow for envelope
    eshadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    esdraw = ImageDraw.Draw(eshadow)
    esdraw.rounded_rectangle((env_x0, env_y0 + 24, env_x1, env_y1 + 24), radius=92, fill=(8, 14, 52, 115))
    eshadow = eshadow.filter(ImageFilter.GaussianBlur(radius=34))
    art = Image.alpha_composite(art, eshadow)

    # Envelope back pocket (slightly darker cool white)
    env_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    edraw = ImageDraw.Draw(env_layer)
    edraw.rounded_rectangle((env_x0, env_y0, env_x1, env_y1), radius=92, fill=(232, 240, 255, 255))

    # Left & right & bottom envelope folds for crisp origami depth
    cx = (env_x0 + env_x1) // 2
    cy_fold = env_y0 + 410
    # Left triangle
    edraw.polygon([(env_x0, env_y0 + 30), (cx, cy_fold), (env_x0, env_y1 - 30)], fill=(244, 248, 255, 255))
    # Right triangle
    edraw.polygon([(env_x1, env_y0 + 30), (cx, cy_fold), (env_x1, env_y1 - 30)], fill=(240, 246, 255, 255))
    # Bottom fold triangle (pure crisp luminous white)
    edraw.polygon(
        [(env_x0 + 28, env_y1), (cx, cy_fold - 45), (env_x1 - 28, env_y1)],
        fill=(255, 255, 255, 255),
    )
    # Crisp subtle fold lines
    edraw.line([(env_x0 + 34, env_y0 + 26), (cx, cy_fold)], fill=(190, 208, 242, 220), width=10)
    edraw.line([(env_x1 - 34, env_y0 + 26), (cx, cy_fold)], fill=(190, 208, 242, 220), width=10)
    edraw.line([(env_x0 + 36, env_y1 - 20), (cx - 120, cy_fold + 54)], fill=(208, 222, 248, 210), width=8)
    edraw.line([(env_x1 - 36, env_y1 - 20), (cx + 120, cy_fold + 54)], fill=(208, 222, 248, 210), width=8)

    # Mask envelope to rounded rectangle so polygon corners stay smooth
    env_mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(env_mask).rounded_rectangle((env_x0, env_y0, env_x1, env_y1), radius=92, fill=255)
    env_clipped = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    env_clipped.paste(env_layer, (0, 0), env_mask)

    art = Image.alpha_composite(art, env_clipped)

    # Subtle bottom-right mini badge indicator on envelope for schedule pulse
    badge_cx, badge_cy, badge_r = env_x1 - 126, env_y1 - 118, 66
    adraw = ImageDraw.Draw(art)
    adraw.ellipse(
        (badge_cx - badge_r - 12, badge_cy - badge_r - 12, badge_cx + badge_r + 12, badge_cy + badge_r + 12),
        fill=(255, 255, 255, 255),
    )
    adraw.ellipse(
        (badge_cx - badge_r, badge_cy - badge_r, badge_cx + badge_r, badge_cy + badge_r),
        fill=(255, 108, 62, 255),
    )
    # White check/clock tick inside coral badge
    adraw.line(
        [(badge_cx, badge_cy - 30), (badge_cx, badge_cy + 4), (badge_cx + 24, badge_cy + 18)],
        fill=(255, 255, 255, 255),
        width=16,
        joint="curve",
    )

    canvas = Image.alpha_composite(canvas, art)
    return canvas.resize((1024, 1024), Image.Resampling.LANCZOS)


def generate_xcassets(master_1024: Image.Image) -> None:
    APPICONSET_DIR.mkdir(parents=True, exist_ok=True)
    ACCENT_DIR.mkdir(parents=True, exist_ok=True)

    # Root Contents.json
    (XCASSETS_DIR / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )

    # AccentColor.colorset/Contents.json (rich cobalt-indigo accent)
    accent_json = {
        "colors": [
            {
                "color": {
                    "color-space": "srgb",
                    "components": {"alpha": "1.000", "blue": "0.878", "green": "0.451", "red": "0.184"},
                },
                "idiom": "universal",
            }
        ],
        "info": {"author": "xcode", "version": 1},
    }
    (ACCENT_DIR / "Contents.json").write_text(json.dumps(accent_json, indent=2) + "\n", encoding="utf-8")

    sizes = [16, 32, 64, 128, 256, 512, 1024]
    for sz in sizes:
        out_path = APPICONSET_DIR / f"icon_{sz}.png"
        resized = master_1024 if sz == 1024 else master_1024.resize((sz, sz), Image.Resampling.LANCZOS)
        resized.save(out_path, format="PNG")

    appicon_contents = {
        "images": [
            {"filename": "icon_16.png", "idiom": "mac", "scale": "1x", "size": "16x16"},
            {"filename": "icon_32.png", "idiom": "mac", "scale": "2x", "size": "16x16"},
            {"filename": "icon_32.png", "idiom": "mac", "scale": "1x", "size": "32x32"},
            {"filename": "icon_64.png", "idiom": "mac", "scale": "2x", "size": "32x32"},
            {"filename": "icon_128.png", "idiom": "mac", "scale": "1x", "size": "128x128"},
            {"filename": "icon_256.png", "idiom": "mac", "scale": "2x", "size": "128x128"},
            {"filename": "icon_256.png", "idiom": "mac", "scale": "1x", "size": "256x256"},
            {"filename": "icon_512.png", "idiom": "mac", "scale": "2x", "size": "256x256"},
            {"filename": "icon_512.png", "idiom": "mac", "scale": "1x", "size": "512x512"},
            {"filename": "icon_1024.png", "idiom": "mac", "scale": "2x", "size": "512x512"},
        ],
        "info": {"author": "xcode", "version": 1},
    }
    (APPICONSET_DIR / "Contents.json").write_text(json.dumps(appicon_contents, indent=2) + "\n", encoding="utf-8")


def generate_icns(master_1024: Image.Image) -> None:
    iconset_dir = ASSETS_DIR / "AppIcon.iconset"
    if iconset_dir.exists():
        shutil.rmtree(iconset_dir)
    iconset_dir.mkdir(parents=True, exist_ok=True)

    mapping = {
        "icon_16x16.png": 16,
        "icon_16x16@2x.png": 32,
        "icon_32x32.png": 32,
        "icon_32x32@2x.png": 64,
        "icon_128x128.png": 128,
        "icon_128x128@2x.png": 256,
        "icon_256x256.png": 256,
        "icon_256x256@2x.png": 512,
        "icon_512x512.png": 512,
        "icon_512x512@2x.png": 1024,
    }
    for name, sz in mapping.items():
        img = master_1024 if sz == 1024 else master_1024.resize((sz, sz), Image.Resampling.LANCZOS)
        img.save(iconset_dir / name, format="PNG")

    icns_path = ASSETS_DIR / "AppIcon.icns"
    subprocess.run(["iconutil", "-c", "icns", str(iconset_dir), "-o", str(icns_path)], check=True)
    shutil.rmtree(iconset_dir)


def generate_dmg_background() -> None:
    """Create a 660x420 branded DMG background using 2x supersampling."""
    W, H = 1320, 840
    bg = Image.new("RGB", (W, H), (245, 247, 252))
    px = bg.load()
    c_top = (244, 247, 254)
    c_bot = (229, 236, 250)
    for y in range(H):
        t = y / float(H - 1)
        col = lerp_color(c_top, c_bot, t)
        for x in range(W):
            px[x, y] = col

    img = bg.convert("RGBA")
    draw = ImageDraw.Draw(img)

    # Top subtle indigo accent strip
    draw.rectangle((0, 0, W, 12), fill=(46, 86, 206, 255))

    # Subtle decorative soft circles
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow)
    gdraw.ellipse((60, 140, 600, 680), fill=(62, 110, 232, 22))
    gdraw.ellipse((720, 140, 1260, 680), fill=(255, 114, 68, 18))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=60))
    img = Image.alpha_composite(img, glow)
    draw = ImageDraw.Draw(img)

    # Subtle drag arrow between app (x=340) and Applications (x=980) centered around y=420
    ax0, ax1, ay = 550, 770, 420
    draw.line([(ax0, ay), (ax1 - 24, ay)], fill=(74, 104, 188, 175), width=10)
    draw.polygon([(ax1, ay), (ax1 - 34, ay - 22), (ax1 - 34, ay + 22)], fill=(74, 104, 188, 195))

    # Load system font if available
    font_title = None
    font_sub = None
    for fpath in [
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/HelveticaNeue.ttc",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
    ]:
        if os.path.exists(fpath):
            try:
                font_title = ImageFont.truetype(fpath, 44)
                font_sub = ImageFont.truetype(fpath, 24)
                break
            except Exception:
                pass
    if font_title is None:
        font_title = ImageFont.load_default()
        font_sub = ImageFont.load_default()

    title_text = "MailPulse"
    sub_text = "Drag MailPulse to Applications to install"
    tbox = draw.textbbox((0, 0), title_text, font=font_title)
    sbox = draw.textbbox((0, 0), sub_text, font=font_sub)
    draw.text(((W - (tbox[2] - tbox[0])) // 2, 72), title_text, fill=(28, 42, 88, 255), font=font_title)
    draw.text(((W - (sbox[2] - sbox[0])) // 2, 718), sub_text, fill=(92, 108, 146, 255), font=font_sub)

    out = img.convert("RGB").resize((660, 420), Image.Resampling.LANCZOS)
    out.save(ASSETS_DIR / "dmg_background.png", format="PNG")


def main() -> None:
    ASSETS_DIR.mkdir(parents=True, exist_ok=True)
    master = render_master_icon()
    master.save(ASSETS_DIR / "icon_preview.png", format="PNG")
    generate_xcassets(master)
    generate_icns(master)
    generate_dmg_background()
    print("Generated icon_preview.png, AppIcon.appiconset, AppIcon.icns, and dmg_background.png")


if __name__ == "__main__":
    main()
