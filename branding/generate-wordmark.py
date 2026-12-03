#!/usr/bin/env python3
"""Render any ASCII/Unicode art file (e.g. screensaver.txt) into Omarchy boot,
login, and shutdown branding with selectable style & color palette:

  --text         Path to ASCII art file (e.g. screensaver.txt)
  --style        5-band | horizontal | vertical | solid
  --palette      theme | viteplus | emerald | tokyonight | rosepine | amber | crimson | mono | #rrggbb
  --accent       Fallback 6-digit hex accent when --palette=theme
  --png          Plymouth boot/LUKS logo.png (transparent, ~800px wide)
  --shutdown-png Plymouth & ShutdownCover shutdown.png (centered on black)
  --qml          greetd login screen Logo.qml
"""

import argparse
import colorsys
import json
import re
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

FONT_CANDIDATES = [
    "/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Bold.ttf",
    "/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf",
    "/usr/share/fonts/noto/NotoSansMono-Bold.ttf",
    "/usr/share/fonts/noto/NotoSansMono-Regular.ttf",
]

PALETTES: dict[str, list[tuple[int, int, int]]] = {
    "tte_blackhole": [(255, 204, 13), (255, 115, 38), (255, 25, 77), (191, 38, 105), (112, 42, 140)],
    "tte_bubbles":   [(211, 58, 255), (115, 149, 196), (67, 194, 167), (2, 255, 127)],
    "tte_fireworks": [(136, 247, 226), (68, 212, 146), (245, 235, 103), (255, 161, 92), (250, 35, 62)],
    "tte_burn":      [(255, 247, 93), (254, 101, 13), (138, 0, 60), (81, 1, 0)],
    "tte_waves":     [(240, 255, 101), (255, 177, 2), (49, 160, 212)],
    "tte_laser":     [(255, 230, 128), (255, 123, 0), (55, 108, 255)],
    "tte_rainbow":   [(232, 20, 22), (255, 165, 0), (250, 235, 54), (121, 195, 20), (72, 125, 231), (75, 54, 157)],
    "tte_vhs":       [(255, 45, 45), (0, 255, 128), (55, 120, 255)],
    "tte_neon":      [(138, 0, 138), (0, 209, 255), (255, 255, 255)],
    "tte_synth":     [(255, 0, 127), (122, 4, 235), (0, 209, 255)],
    "tte_aurora":    [(0, 220, 130), (0, 209, 255), (140, 81, 252)],
    "tte_matrix":    [(0, 95, 20), (0, 255, 65), (184, 255, 201)],
    "viteplus":      [(65, 209, 255), (100, 108, 255), (140, 81, 252), (189, 52, 254)],
    "emerald":       [(0, 220, 130)],
    "tokyonight":    [(122, 162, 247)],
    "rosepine":      [(235, 188, 186)],
    "mono":          [(248, 250, 252)],
}


def hex_to_rgb(h: str) -> tuple[int, int, int]:
    h = h.lstrip("#").lower()
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))


def rgb_to_hex(rgb: tuple[int, int, int]) -> str:
    return f"{rgb[0]:02x}{rgb[1]:02x}{rgb[2]:02x}"


def pick_font(size: int) -> ImageFont.FreeTypeFont:
    for path in FONT_CANDIDATES:
        if Path(path).is_file():
            return ImageFont.truetype(path, size=size)
    return ImageFont.load_default()


def shade_bands_rgb(rgb: tuple[int, int, int]) -> list[tuple[int, int, int]]:
    r, g, b = rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0
    h, l, s = colorsys.rgb_to_hls(r, g, b)
    mid = max(0.45, min(0.72, l))
    lightnesses = (
        min(0.92, mid + (1.0 - mid) * 0.62),
        min(0.84, mid + (1.0 - mid) * 0.30),
        mid,
        max(0.28, mid * 0.66),
        max(0.18, mid * 0.38),
    )
    saturations = (s, s, s, s * 0.65, s * 0.50)
    out = []
    for li, si in zip(lightnesses, saturations):
        rr, gg, bb = colorsys.hls_to_rgb(h, li, si)
        out.append((round(rr * 255), round(gg * 255), round(bb * 255)))
    return out


def lerp_stops(stops: list[tuple[int, int, int]], t: float) -> tuple[int, int, int]:
    if len(stops) == 1:
        return stops[0]
    t = max(0.0, min(1.0, t))
    pos = t * (len(stops) - 1)
    idx = min(int(pos), len(stops) - 2)
    f = pos - idx
    c0, c1 = stops[idx], stops[idx + 1]
    return (
        round(c0[0] + (c1[0] - c0[0]) * f),
        round(c0[1] + (c1[1] - c0[1]) * f),
        round(c0[2] + (c1[2] - c0[2]) * f),
    )


def resolve_stops(palette: str, accent_hex: str) -> list[tuple[int, int, int]]:
    p = palette.strip().lower()
    if p in PALETTES:
        return PALETTES[p]
    if re.fullmatch(r"#?[0-9a-f]{6}", p):
        return [hex_to_rgb(p)]
    return [hex_to_rgb(accent_hex)]


def clean_art(text: str) -> str:
    lines = [line.rstrip() for line in text.splitlines()]
    while lines and not lines[0].strip():
        lines.pop(0)
    while lines and not lines[-1].strip():
        lines.pop()
    if not lines:
        return "CHAZ"
    min_indent = min((len(l) - len(l.lstrip(" ")) for l in lines if l.strip()), default=0)
    return "\n".join(l[min_indent:] for l in lines)


def render_shaded_logo(art: str, style: str, palette: str, accent_hex: str, target_width: int = 800) -> Image.Image:
    font = pick_font(72)
    dummy = Image.new("L", (1, 1), 0)
    draw = ImageDraw.Draw(dummy)
    bbox = draw.multiline_textbbox((0, 0), art, font=font, spacing=4)
    w = max(1, bbox[2] - bbox[0])
    h = max(1, bbox[3] - bbox[1])

    mask = Image.new("L", (w + 16, h + 16), 0)
    mdraw = ImageDraw.Draw(mask)
    mdraw.multiline_text((8 - bbox[0], 8 - bbox[1]), art, fill=255, font=font, spacing=4)
    tight = mask.getbbox()
    if tight:
        mask = mask.crop(tight)

    mw, mh = mask.size
    scale = min(target_width / max(1, mw), 260 / max(1, mh))
    new_w = max(1, round(mw * scale))
    new_h = max(1, round(mh * scale))
    mask = mask.resize((new_w, new_h), Image.Resampling.LANCZOS)

    stops = resolve_stops(palette, accent_hex)
    color_img = Image.new("RGB", (new_w, new_h), stops[0])
    cdraw = ImageDraw.Draw(color_img)

    if style == "solid":
        cdraw.rectangle([0, 0, new_w, new_h], fill=stops[0])
    elif style == "horizontal":
        grad_stops = stops if len(stops) > 1 else [shade_bands_rgb(stops[0])[0], stops[0], shade_bands_rgb(stops[0])[4]]
        for x in range(new_w):
            t = x / max(1, new_w - 1)
            cdraw.line([(x, 0), (x, new_h)], fill=lerp_stops(grad_stops, t))
    elif style == "vertical":
        grad_stops = stops if len(stops) > 1 else shade_bands_rgb(stops[0])
        for y in range(new_h):
            t = y / max(1, new_h - 1)
            cdraw.line([(0, y), (new_w, y)], fill=lerp_stops(grad_stops, t))
    elif style in ("diagonal", "rev_diag", "radial", "center_split"):
        grad_stops = stops if len(stops) > 1 else [shade_bands_rgb(stops[0])[0], stops[0], shade_bands_rgb(stops[0])[4]]
        # Render gradient at 1/4 resolution and upscale smoothly for instant speed
        gw, gh = max(2, new_w // 4), max(2, new_h // 4)
        small = Image.new("RGB", (gw, gh))
        px = small.load()
        for y in range(gh):
            ny = y / max(1, gh - 1)
            for x in range(gw):
                nx = x / max(1, gw - 1)
                if style == "diagonal":
                    t = (nx + ny) * 0.5
                elif style == "rev_diag":
                    t = (nx + (1.0 - ny)) * 0.5
                elif style == "center_split":
                    t = abs(nx - 0.5) * 2.0
                else:
                    dx, dy = (nx - 0.5) * 2.0, (ny - 0.5) * 2.0
                    t = min(1.0, (dx * dx + dy * dy) ** 0.5)
                px[x, y] = lerp_stops(grad_stops, t)
        color_img = small.resize((new_w, new_h), Image.Resampling.BILINEAR)
    else:
        # 5-band stepped (Omarchy signature)
        bands = (
            [lerp_stops(stops, i / 4) for i in range(5)]
            if len(stops) > 1
            else shade_bands_rgb(stops[0])
        )
        band_rows = [(0, 5), (5, 7), (7, 11), (11, 14), (14, 19)]
        for (s0, s1), col in zip(band_rows, bands):
            y0 = int(round(new_h * s0 / 19))
            y1 = int(round(new_h * s1 / 19))
            cdraw.rectangle([0, y0, new_w, y1], fill=col)

    rgba = color_img.convert("RGBA")
    rgba.putalpha(mask)
    return rgba


def render_shutdown_png(logo: Image.Image) -> Image.Image:
    w, h = logo.size
    pad = max(40, int(w * 0.08))
    canvas = Image.new("RGB", (w + pad * 2, h + pad * 2), (0, 0, 0))
    canvas.paste(logo, (pad, pad), logo)
    return canvas


def render_qml(art: str, style: str, palette: str, accent_hex: str) -> str:
    art_js = json.dumps(art)
    use_theme = (palette.strip().lower() == "theme")
    stops = resolve_stops(palette, accent_hex)
    hex_stops = [f"#{rgb_to_hex(c)}" for c in stops]
    fixed_color_js = json.dumps(hex_stops[0])

    if style == "solid":
        color_expr = "logo.color" if use_theme else f'"{hex_stops[0]}"'
        return f'''import QtQuick

Item {{
  id: logo
  property color color
  width: 810
  height: 190
  readonly property string artText: {art_js}

  FontLoader {{
    id: mono
    source: "file:///usr/share/fonts/noto/NotoSansMono-Regular.ttf"
  }}

  Text {{
    id: metrics
    visible: false
    text: logo.artText
    textFormat: Text.PlainText
    font.family: mono.name
    font.pixelSize: 48
    font.bold: true
    lineHeight: 1.0
  }}

  readonly property real glyphScale: metrics.implicitWidth > 0 && metrics.implicitHeight > 0
    ? Math.min(width / metrics.implicitWidth, height / metrics.implicitHeight)
    : 1

  Text {{
    anchors.centerIn: parent
    text: logo.artText
    textFormat: Text.PlainText
    font.family: mono.name
    font.pixelSize: Math.max(8, Math.round(48 * logo.glyphScale))
    font.bold: true
    lineHeight: 1.0
    color: {color_expr}
  }}
}}
'''

    base_expr = "color" if use_theme else f"Qt.color({fixed_color_js})"
    return f'''import QtQuick

// Custom screensaver-text wordmark, shaded into five horizontal bands.
Item {{
  id: logo

  property color color

  width: 810
  height: 190

  readonly property string artText: {art_js}

  FontLoader {{
    id: mono
    source: "file:///usr/share/fonts/noto/NotoSansMono-Regular.ttf"
  }}

  Text {{
    id: metrics
    visible: false
    text: logo.artText
    textFormat: Text.PlainText
    font.family: mono.name
    font.pixelSize: 48
    font.bold: true
    lineHeight: 1.0
  }}

  readonly property real glyphScale: metrics.implicitWidth > 0 && metrics.implicitHeight > 0
    ? Math.min(width / metrics.implicitWidth, height / metrics.implicitHeight)
    : 1
  readonly property real renderWidth: metrics.implicitWidth * glyphScale
  readonly property real renderHeight: metrics.implicitHeight * glyphScale
  readonly property real offsetX: (width - renderWidth) / 2
  readonly property real offsetY: (height - renderHeight) / 2

  readonly property var bands: {{
    const c = {base_expr}
    const h = c.hslHue < 0 ? 0 : c.hslHue
    const l = c.hslLightness
    const s = c.hslSaturation
    const mid = Math.max(0.45, Math.min(0.72, l))
    return [
      {{ start: 0, end: 5, color: Qt.hsla(h, s, Math.min(0.92, mid + (1 - mid) * 0.62), 1) }},
      {{ start: 5, end: 7, color: Qt.hsla(h, s, Math.min(0.84, mid + (1 - mid) * 0.30), 1) }},
      {{ start: 7, end: 11, color: Qt.hsla(h, s, mid, 1) }},
      {{ start: 11, end: 14, color: Qt.hsla(h, s * 0.65, Math.max(0.28, mid * 0.66), 1) }},
      {{ start: 14, end: 19, color: Qt.hsla(h, s * 0.50, Math.max(0.18, mid * 0.38), 1) }}
    ]
  }}

  Repeater {{
    model: logo.bands

    Item {{
      required property var modelData

      x: logo.offsetX
      y: logo.offsetY + logo.renderHeight * modelData.start / 19
      width: logo.renderWidth
      height: logo.renderHeight * (modelData.end - modelData.start) / 19
      clip: true

      Text {{
        y: -(logo.renderHeight * modelData.start / 19)
        text: logo.artText
        textFormat: Text.PlainText
        font.family: mono.name
        font.pixelSize: Math.max(8, Math.round(48 * logo.glyphScale))
        font.bold: true
        lineHeight: 1.0
        color: modelData.color
      }}
    }}
  }}
}}
'''


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--text", type=Path, required=True, help="Path to screensaver.txt")
    parser.add_argument("--style", default="5-band", choices=["5-band", "diagonal", "rev_diag", "radial", "center_split", "horizontal", "vertical", "solid"])
    parser.add_argument("--palette", default="theme", help="theme|viteplus|emerald|tokyonight|rosepine|amber|crimson|mono|#rrggbb")
    parser.add_argument("--accent", default="7d82d9", help="6-digit hex accent color when palette=theme")
    parser.add_argument("--png", type=Path, help="Output PNG path for Plymouth boot/LUKS logo")
    parser.add_argument("--shutdown-png", type=Path, help="Output PNG path for shutdown screen")
    parser.add_argument("--qml", type=Path, help="Output Logo.qml path for greetd login screen")
    args = parser.parse_args()

    accent = args.accent.lstrip("#").lower()
    if not re.fullmatch(r"[0-9a-f]{6}", accent):
        raise SystemExit(f"Invalid hex accent color: {args.accent}")

    art = clean_art(args.text.read_text(encoding="utf-8"))
    logo = None
    if args.png or args.shutdown_png:
        logo = render_shaded_logo(art, args.style, args.palette, accent)

    if args.png and logo is not None:
        args.png.parent.mkdir(parents=True, exist_ok=True)
        logo.save(args.png, format="PNG")

    if args.shutdown_png and logo is not None:
        args.shutdown_png.parent.mkdir(parents=True, exist_ok=True)
        render_shutdown_png(logo).save(args.shutdown_png, format="PNG")

    if args.qml:
        args.qml.parent.mkdir(parents=True, exist_ok=True)
        args.qml.write_text(render_qml(art, args.style, args.palette, accent), encoding="utf-8")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
