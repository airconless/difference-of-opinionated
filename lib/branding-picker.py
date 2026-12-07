#!/usr/bin/env python3
"""TAAG-inspired interactive Branding studio (stdlib only, optional figlet support).

Tabs:
  1. Text          Type your wordmark text (live ASCII preview updates per keystroke)
  2. Font          Pick ASCII/Unicode font (built-in fonts + current screensaver.txt + figlet if installed)
  3. Style & Color Pick shading style (5-band / horizontal / vertical / solid) & color palette
  4. Targets       Choose which screens to brand (screensaver, about, Limine, Plymouth, greetd)
"""

import colorsys
import json
import os
import sys
import termios
import tty
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from flf import render_flf
from tui import ACCENT, BG_TAB, BOLD, RAIL, RESET, SUB, TEXT, WARN, open_tty, read_key

# --- Built-in TAAG-style fonts (zero external dependencies) ---

# 3-row ANSI Compact block font (matches the CLI's DIFFERENCE OF OPINIONATED banner)
ANSI_COMPACT: dict[str, tuple[str, str, str]] = {
    "A": ("█▀█", "█▀█", "▀░▀"), "B": ("█▀▄", "█▀▄", "▀▀░"), "C": ("█▀▀", "█░░", "▀▀▀"),
    "D": ("█▀▄", "█░█", "▀▀░"), "E": ("█▀▀", "█▀▀", "▀▀▀"), "F": ("█▀▀", "█▀▀", "▀░░"),
    "G": ("█▀▀", "█░█", "▀▀▀"), "H": ("█░█", "█▀█", "▀░▀"), "I": ("▀█▀", "░█░", "▀▀▀"),
    "J": ("░░█", "░░█", "▀▀░"), "K": ("█░█", "█▀▄", "▀░▀"), "L": ("█░░", "█░░", "▀▀▀"),
    "M": ("█▄█", "█░█", "▀░▀"), "N": ("█▀█", "█░█", "▀░▀"), "O": ("█▀█", "█░█", "▀▀▀"),
    "P": ("█▀█", "█▀▀", "▀░░"), "Q": ("█▀█", "█▄█", "░▀▀"), "R": ("█▀▄", "█▀▄", "▀░▀"),
    "S": ("█▀▀", "▀▀█", "▀▀▀"), "T": ("▀█▀", "░█░", "░▀░"), "U": ("█░█", "█░█", "▀▀▀"),
    "V": ("█░█", "█░█", "░▀░"), "W": ("█░█", "█▄█", "▀░▀"), "X": ("█░█", "▄▀▄", "▀░▀"),
    "Y": ("█░█", "░█░", "░▀░"), "Z": ("▀▀█", "░█░", "▀▀▀"),
    "0": ("█▀█", "█░█", "▀▀▀"), "1": ("▄█░", "░█░", "▀▀▀"), "2": ("▀▀█", "█▀▀", "▀▀▀"),
    "3": ("▀▀█", "░▀█", "▀▀▀"), "4": ("█░█", "▀▀█", "░░▀"), "5": ("█▀▀", "▀▀█", "▀▀▀"),
    "6": ("█▀▀", "█▀█", "▀▀▀"), "7": ("▀▀█", "░░█", "░░▀"), "8": ("█▀█", "█▀█", "▀▀▀"),
    "9": ("█▀█", "▀▀█", "▀▀▀"), "-": ("░░░", "▀▀▀", "░░░"), " ": ("░░", "░░", "░░"),
}

# 5-row bold pixel font (A-Z, 0-9, space)
PIXEL_5: dict[str, tuple[str, ...]] = {
    "A": (" ███ ", "█   █", "█████", "█   █", "█   █"),
    "B": ("████ ", "█   █", "████ ", "█   █", "████ "),
    "C": (" ████", "█    ", "█    ", "█    ", " ████"),
    "D": ("████ ", "█   █", "█   █", "█   █", "████ "),
    "E": ("█████", "█    ", "████ ", "█    ", "█████"),
    "F": ("█████", "█    ", "████ ", "█    ", "█    "),
    "G": (" ████", "█    ", "█  ██", "█   █", " ████"),
    "H": ("█   █", "█   █", "█████", "█   █", "█   █"),
    "I": ("█████", "  █  ", "  █  ", "  █  ", "█████"),
    "J": ("  ███", "    █", "    █", "█   █", " ███ "),
    "K": ("█   █", "█  █ ", "███  ", "█  █ ", "█   █"),
    "L": ("█    ", "█    ", "█    ", "█    ", "█████"),
    "M": ("█   █", "██ ██", "█ █ █", "█   █", "█   █"),
    "N": ("█   █", "██  █", "█ █ █", "█  ██", "█   █"),
    "O": (" ███ ", "█   █", "█   █", "█   █", " ███ "),
    "P": ("████ ", "█   █", "████ ", "█    ", "█    "),
    "Q": (" ███ ", "█   █", "█ █ █", "█  █ ", " ██ █"),
    "R": ("████ ", "█   █", "████ ", "█  █ ", "█   █"),
    "S": (" ████", "█    ", " ███ ", "    █", "████ "),
    "T": ("█████", "  █  ", "  █  ", "  █  ", "  █  "),
    "U": ("█   █", "█   █", "█   █", "█   █", " ███ "),
    "V": ("█   █", "█   █", "█   █", " █ █ ", "  █  "),
    "W": ("█   █", "█   █", "█ █ █", "██ ██", "█   █"),
    "X": ("█   █", " █ █ ", "  █  ", " █ █ ", "█   █"),
    "Y": ("█   █", " █ █ ", "  █  ", "  █  ", "  █  "),
    "Z": ("█████", "   █ ", "  █  ", " █   ", "█████"),
    "0": (" ███ ", "█  ██", "█ █ █", "██  █", " ███ "),
    "1": ("  █  ", " ██  ", "  █  ", "  █  ", "█████"),
    "2": (" ███ ", "█   █", "  ██ ", " █   ", "█████"),
    "3": ("████ ", "    █", " ███ ", "    █", "████ "),
    "4": ("█   █", "█   █", "█████", "    █", "    █"),
    "5": ("█████", "█    ", "████ ", "    █", "████ "),
    "6": (" ███ ", "█    ", "████ ", "█   █", " ███ "),
    "7": ("█████", "   █ ", "  █  ", " █   ", " █   "),
    "8": (" ███ ", "█   █", " ███ ", "█   █", " ███ "),
    "9": (" ███ ", "█   █", " ████", "    █", " ███ "),
    "-": ("     ", "     ", "█████", "     ", "     "),
    " ": ("   ", "   ", "   ", "   ", "   "),
}

STYLES = [
    ("5-band",      "5-band stepped",      "Omarchy's signature 5-band horizontal shading"),
    ("diagonal",    "Diagonal gradient",   "TTE diagonal sweep (top-left → bottom-right)"),
    ("rev_diag",    "Reverse diagonal",    "TTE diagonal sweep (bottom-left → top-right)"),
    ("radial",      "Radial gradient",     "TTE radial glow from center outward"),
    ("center_split","Center split",        "mirrored gradient radiating left & right from center"),
    ("horizontal",  "Horizontal gradient", "smooth left-to-right gradient"),
    ("vertical",    "Vertical gradient",   "smooth top-to-bottom gradient"),
    ("solid",       "Solid / flat",        "single crisp color"),
]

PALETTES = [
    ("theme",         "Theme accent",  "follows your active Omarchy theme"),
    ("tte_blackhole", "Blackhole",     "gold → solar orange → crimson → cosmic violet"),
    ("tte_bubbles",   "Bubbles",       "neon orchid → steel blue → teal → electric mint"),
    ("tte_fireworks", "Fireworks",     "ice mint → emerald → lemon → tangerine → cherry"),
    ("tte_burn",      "Burn",          "white-hot yellow → flame orange → deep crimson"),
    ("tte_waves",     "Waves",         "electric lime → amber gold → ocean blue"),
    ("tte_laser",     "Laser Etch",    "laser gold → plasma orange → electric blue"),
    ("tte_rainbow",   "Color Shift",   "full 6-stop vivid rainbow spectrum"),
    ("tte_vhs",       "VHS Tape",      "retro RGB phosphor split"),
    ("tte_neon",      "TTE Neon",      "magenta → cyan → white"),
    ("tte_synth",     "Synthwave",     "hot pink → electric purple → cyan"),
    ("tte_aurora",    "Aurora",        "emerald → sky cyan → violet"),
    ("tte_matrix",    "Matrix",        "deep green → phosphor green → mint"),
    ("viteplus",      "Vibe Code",     "cyan → indigo → violet → magenta"),
    ("emerald",       "Emerald",       "#00DC82"),
    ("tokyonight",    "Tokyo Night",   "#7AA2F7"),
    ("rosepine",      "Rose Pine",     "#EBBCBA"),
    ("mono",          "Monochrome",    "#F8FAFC"),
]

PALETTE_RGB: dict[str, list[tuple[int, int, int]]] = {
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

TARGETS = [
    ("screensaver", "screensaver.txt",         "Omarchy idle screensaver"),
    ("about",       "about.txt",               "Omarchy About window"),
    ("limine",      "Limine bootloader",       "bootloader title & OS entry (requires sudo)"),
    ("plymouth",    "Plymouth boot & shutdown","LUKS unlock & shutdown screen (requires sudo)"),
    ("greetd",      "greetd & startup cover",  "login screen, startup cover & pacman hook (requires sudo)"),
]


def hex_to_rgb(h: str) -> tuple[int, int, int]:
    h = h.lstrip("#").lower()
    if len(h) != 6:
        return (125, 130, 217)
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))


def shade_bands(rgb: tuple[int, int, int]) -> list[tuple[int, int, int]]:
    r, g, b = rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0
    h, l, s = colorsys.rgb_to_hls(r, g, b)
    mid = max(0.45, min(0.72, l))
    ls = (min(0.92, mid + (1 - mid) * 0.62), min(0.84, mid + (1 - mid) * 0.30), mid, max(0.28, mid * 0.66), max(0.18, mid * 0.38))
    ss = (s, s, s, s * 0.65, s * 0.50)
    return [tuple(round(c * 255) for c in colorsys.hls_to_rgb(h, li, si)) for li, si in zip(ls, ss)]


def lerp_stops(stops: list[tuple[int, int, int]], t: float) -> tuple[int, int, int]:
    if len(stops) == 1:
        return stops[0]
    t = max(0.0, min(1.0, t))
    pos = t * (len(stops) - 1)
    idx = min(int(pos), len(stops) - 2)
    f = pos - idx
    c0, c1 = stops[idx], stops[idx + 1]
    return tuple(round(c0[i] + (c1[i] - c0[i]) * f) for i in range(3))


def render_font(text: str, font_id: str, existing_art: str) -> str:
    if font_id == "current":
        return existing_art
    if not text.strip():
        return ""
    clean = text.strip().upper()
    if font_id == "ansi_compact":
        rows = ["░", "░", "░"]
        for ch in clean:
            g = ANSI_COMPACT.get(ch, ANSI_COMPACT[" "])
            for i in range(3):
                rows[i] += g[i] + "░"
        return "\n".join(rows)
    if font_id == "block":
        rows = [""] * 5
        for ch in clean:
            g = PIXEL_5.get(ch, PIXEL_5[" "])
            for i in range(5):
                rows[i] += g[i] + "  "
        return "\n".join(r.rstrip() for r in rows)
    if font_id == "banner":
        rows = [""] * 5
        for ch in clean:
            g = PIXEL_5.get(ch, PIXEL_5[" "])
            for i in range(5):
                rows[i] += g[i].replace("█", "#") + "  "
        return "\n".join(r.rstrip() for r in rows)
    if font_id == "spaced":
        return "  ".join(list(clean))
    if font_id.startswith("flf:"):
        fpath = Path(font_id.split(":", 1)[1])
        try:
            return render_flf(text.strip(), fpath)
        except Exception:
            pass
    return existing_art


def colorize_lines(art: str, style: str, palette: str, theme_rgb: tuple[int, int, int]) -> list[str]:
    lines = art.splitlines() or [""]
    if os.environ.get("NO_COLOR"):
        return lines
    stops = PALETTE_RGB.get(palette, [theme_rgb])
    n_rows = max(1, len(lines))
    max_cols = max((len(l) for l in lines), default=1)
    gstops = stops if len(stops) > 1 else [shade_bands(stops[0])[0], stops[0], shade_bands(stops[0])[4]]
    out = []
    for r_idx, line in enumerate(lines):
        if style == "solid":
            R, G, B = stops[0]
            out.append(f"\033[1;38;2;{R};{G};{B}m{line}{RESET}")
        elif style in ("horizontal", "diagonal", "rev_diag", "radial", "center_split"):
            buf = ["\033[1m"]
            for c_idx, ch in enumerate(line):
                nx = c_idx / max(1, max_cols - 1)
                ny = r_idx / max(1, n_rows - 1)
                if style == "horizontal":
                    t = nx
                elif style == "diagonal":
                    t = (nx + ny) * 0.5
                elif style == "rev_diag":
                    t = (nx + (1.0 - ny)) * 0.5
                elif style == "center_split":
                    t = abs(nx - 0.5) * 2.0
                else:
                    dx = (nx - 0.5) * 2.0
                    dy = (ny - 0.5) * 2.0
                    t = min(1.0, (dx * dx + dy * dy) ** 0.5)
                R, G, B = lerp_stops(gstops, t)
                buf.append(f"\033[38;2;{R};{G};{B}m{ch}")
            buf.append(RESET)
            out.append("".join(buf))
        elif style == "vertical":
            vstops = stops if len(stops) > 1 else shade_bands(stops[0])
            R, G, B = lerp_stops(vstops, r_idx / max(1, n_rows - 1))
            out.append(f"\033[1;38;2;{R};{G};{B}m{line}{RESET}")
        else:
            bands = [lerp_stops(stops, i / 4) for i in range(5)] if len(stops) > 1 else shade_bands(stops[0])
            b_idx = min(4, int(r_idx * 5 / n_rows))
            R, G, B = bands[b_idx]
            out.append(f"\033[1;38;2;{R};{G};{B}m{line}{RESET}")
    return out


def discover_fonts() -> list[tuple[str, str]]:
    fonts = [
        ("current",      "Current screensaver.txt"),
        ("ansi_compact", "ANSI Compact (block)"),
        ("block",        "Pixel Block (5-row)"),
        ("banner",       "Retro Banner (#)"),
        ("spaced",       "Minimal Spaced"),
    ]
    fonts_dir = Path(__file__).resolve().parent.parent / "branding" / "fonts"
    if fonts_dir.is_dir():
        for flf_file in sorted(fonts_dir.glob("*.flf"), key=lambda p: p.stem.lower()):
            nice = flf_file.stem.replace("-", " ").replace("_", " ").title()
            fonts.append((f"flf:{flf_file}", nice))
    return fonts


def main() -> int:
    # Args: <initial_text> <screensaver_path> <theme_accent_hex> <init_style> <init_palette> <targets_csv> [init_font]
    text_val = sys.argv[1] if len(sys.argv) > 1 else "chaz"
    art_path = Path(sys.argv[2]) if len(sys.argv) > 2 else Path("")
    theme_hex = sys.argv[3] if len(sys.argv) > 3 else "7d82d9"
    init_style = sys.argv[4] if len(sys.argv) > 4 else "5-band"
    init_palette = sys.argv[5] if len(sys.argv) > 5 else "theme"
    targets_csv = sys.argv[6] if len(sys.argv) > 6 else "screensaver,about,limine,plymouth,greetd"
    init_font = sys.argv[7] if len(sys.argv) > 7 else "Delta Corps Priest 1"

    existing_art = art_path.read_text(encoding="utf-8").rstrip("\n") if art_path.is_file() else text_val.upper()
    theme_rgb = hex_to_rgb(theme_hex)
    fonts = discover_fonts()

    font_idx = 0
    if init_font:
        want = init_font.strip().lower()
        for i, (fid, flabel) in enumerate(fonts):
            if fid.lower() == want or flabel.lower() == want or Path(fid.split(":", 1)[-1]).stem.lower() == want:
                font_idx = i
                break
    style_idx = next((i for i, s in enumerate(STYLES) if s[0] == init_style), 0)
    palette_idx = next((i for i, p in enumerate(PALETTES) if p[0] == init_palette), 0)
    enabled_targets = {t for t in targets_csv.split(",") if t}
    target_sel = [t[0] in enabled_targets for t in TARGETS]

    tab_names = ["Text", "Font", "Style & Color", "Targets"]
    tab_idx = 0
    row_idx = 0

    try:
        tty_in, tty_out = open_tty()
    except RuntimeError as exc:
        sys.stderr.write(f"error: {exc}\n")
        return 2
    fd = tty_in.fileno()
    old_attrs = termios.tcgetattr(fd)

    try:
        term_rows = os.get_terminal_size(fd).lines
    except OSError:
        term_rows = 30
    body_rows = 5
    # Fill all remaining vertical terminal space for the live preview (no artificial cap)
    preview_rows = max(12, term_rows - body_rows - 7)
    # 1 tab bar + 1 spacer + body_rows + 1 preview hdr + preview_rows + 1 footer
    total_lines = 1 + 1 + body_rows + 1 + preview_rows + 1

    def render(first: bool = False) -> None:
        if not first:
            tty_out.write(f"\033[{total_lines}A")
        tty_out.write("\033[?7l")

        # Tab bar
        tabs = []
        for idx, name in enumerate(tab_names):
            if idx == tab_idx:
                tabs.append(f"{BG_TAB}{BOLD} {name} {RESET}")
            else:
                tabs.append(f"{SUB} {name} {RESET}")
        tty_out.write(f"\r\033[2K{RAIL}│{RESET}  " + " ".join(tabs) + "\n")
        tty_out.write(f"\r\033[2K{RAIL}│{RESET}\n")

        # Body (fixed body_rows height)
        body: list[str] = []
        if tab_idx == 0:
            body.append(f"  {ACCENT}› {RESET}{BOLD}{TEXT}Branding text:{RESET}  {TEXT}{text_val}{ACCENT}▌{RESET}")
            body.append(f"  {SUB}Type your name or brand — preview updates live below{RESET}")
            if text_val.strip():
                body.append(f"  {SUB}Bootloader & OS label: {TEXT}{text_val.strip()}{RESET}")
        elif tab_idx == 1:
            start = max(0, min(font_idx - body_rows + 1, len(fonts) - body_rows))
            for i in range(start, min(len(fonts), start + body_rows)):
                is_cur = (i == font_idx)
                ptr = f"{ACCENT}› {RESET}" if is_cur else "  "
                dot = f"{ACCENT}●{RESET}" if is_cur else f"{SUB}○{RESET}"
                col = f"{BOLD}{TEXT}" if is_cur else SUB
                body.append(f"  {ptr}{dot} {col}{fonts[i][1]}{RESET}")
        elif tab_idx == 2:
            # Row 0: Look / Style, Row 1: Color palette
            for r_i, (lbl, cur_lbl, desc) in enumerate([
                ("Shading style", STYLES[style_idx][1], STYLES[style_idx][2]),
                ("Color palette", PALETTES[palette_idx][1], PALETTES[palette_idx][2]),
            ]):
                is_cur = (r_i == row_idx)
                ptr = f"{ACCENT}› {RESET}" if is_cur else "  "
                lcol = f"{BOLD}{TEXT}" if is_cur else SUB
                vcol = f"{ACCENT}{BOLD}" if is_cur else SUB
                hint = f"  {TEXT}{desc}{RESET}" if is_cur else ""
                body.append(f"  {ptr}{lcol}{lbl:<16}{RESET} {vcol}‹ {cur_lbl} ›{RESET}{hint}")
        elif tab_idx == 3:
            for i, (_key, lbl, desc) in enumerate(TARGETS):
                is_cur = (i == row_idx)
                is_sel = target_sel[i]
                ptr = f"{ACCENT}› {RESET}" if is_cur else "  "
                box = f"{ACCENT}◼{RESET}" if is_sel else f"{SUB}◻{RESET}"
                lcol = f"{BOLD}{TEXT}" if is_cur else (ACCENT if is_sel else SUB)
                hint = f"  {TEXT}{desc}{RESET}" if is_cur else ""
                body.append(f"  {ptr}{box} {lcol}{lbl}{RESET}{hint}")

        for r in range(body_rows):
            line = body[r] if r < len(body) else ""
            tty_out.write(f"\r\033[2K{RAIL}│{RESET}{line}\n")

        # Live preview pane
        art = render_font(text_val, fonts[font_idx][0], existing_art)
        colored = colorize_lines(art, STYLES[style_idx][0], PALETTES[palette_idx][0], theme_rgb)
        tty_out.write(f"\r\033[2K{RAIL}│{RESET}  {RAIL}── live preview ({fonts[font_idx][1]} · {STYLES[style_idx][1]} · {PALETTES[palette_idx][1]}) ──{RESET}\n")
        for r in range(preview_rows):
            pline = colored[r] if r < len(colored) else ""
            tty_out.write(f"\r\033[2K{RAIL}│{RESET}  {pline}\n")

        # Footer
        enter_hint = "enter save" if tab_idx == len(tab_names) - 1 else "enter next tab"
        if tab_idx == 0:
            footer = f"type text · bksp delete · tab next · {enter_hint} · esc skip"
        elif tab_idx == 2:
            footer = f"←→ cycle · ↑↓ row · tab section · {enter_hint} · esc skip"
        elif tab_idx == 3:
            footer = f"space toggle · ↑↓ row · tab section · {enter_hint} · esc skip"
        elif tab_idx == 1:
            footer = f"↑↓ pick font · ←→ jump 10 · tab section · {enter_hint} · esc skip · {font_idx + 1}/{len(fonts)}"
        else:
            footer = f"↑↓ pick font · tab section · {enter_hint} · esc skip"
        tty_out.write(f"\r\033[2K{RAIL}│{RESET}  {RAIL}{footer}{RESET}\n")
        tty_out.write("\033[?7h")
        tty_out.flush()

    cancelled = False
    interrupted = False
    try:
        # Move focus cleanly to the top of the terminal so the live preview has full room
        tty_out.write("\033[2J\033[H\n")
        tty_out.write(f"{ACCENT}◇  {RESET}{BOLD}{TEXT}Branding studio (TAAG-style live preview){RESET}\n")
        tty_out.write("\033[?25l")
        tty_out.flush()
        tty.setraw(fd)
        render(first=True)

        while True:
            key = read_key(fd)
            if key == "TAB":
                tab_idx = (tab_idx + 1) % len(tab_names)
                row_idx = 0
            elif key == "SHIFT_TAB":
                tab_idx = (tab_idx - 1) % len(tab_names)
                row_idx = 0
            elif key == "ENTER":
                if tab_idx < len(tab_names) - 1:
                    tab_idx += 1
                    row_idx = 0
                else:
                    break
            elif key == "CTRL_C":
                cancelled = True
                interrupted = True
                break
            elif key == "ESC":
                cancelled = True
                break
            elif tab_idx == 0:
                if key == "BACKSPACE":
                    text_val = text_val[:-1]
                    if font_idx == 0:
                        font_idx = 1  # switch off static screensaver.txt once user edits text
                elif key == "SPACE":
                    if len(text_val) < 32:
                        text_val += " "
                        if font_idx == 0:
                            font_idx = 1
                elif len(key) == 1 and key.isprintable():
                    if len(text_val) < 32:
                        text_val += key
                        if font_idx == 0:
                            font_idx = 1
            elif tab_idx == 1:
                if key in ("UP", "k"):
                    font_idx = (font_idx - 1) % len(fonts)
                elif key in ("DOWN", "j"):
                    font_idx = (font_idx + 1) % len(fonts)
                elif key in ("LEFT", "h"):
                    font_idx = (font_idx - 10) % len(fonts)
                elif key in ("RIGHT", "l"):
                    font_idx = (font_idx + 10) % len(fonts)
            elif tab_idx == 2:
                if key in ("UP", "k", "DOWN", "j"):
                    row_idx = 1 - row_idx
                elif key in ("LEFT", "h", "RIGHT", "l", "SPACE"):
                    delta = -1 if key in ("LEFT", "h") else 1
                    if row_idx == 0:
                        style_idx = (style_idx + delta) % len(STYLES)
                    else:
                        palette_idx = (palette_idx + delta) % len(PALETTES)
            elif tab_idx == 3:
                if key in ("UP", "k"):
                    row_idx = (row_idx - 1) % len(TARGETS)
                elif key in ("DOWN", "j"):
                    row_idx = (row_idx + 1) % len(TARGETS)
                elif key in ("SPACE", "x"):
                    target_sel[row_idx] = not target_sel[row_idx]
            render()
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old_attrs)
        tty_out.write(f"\033[{total_lines}A")
        for _ in range(total_lines):
            tty_out.write("\r\033[2K\n")
        tty_out.write(f"\033[{total_lines}A")
        if interrupted:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}cancelled{RESET}\n")
        elif cancelled:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}skipped branding changes{RESET}\n")
        else:
            chosen_targets = [TARGETS[i][0] for i, s in enumerate(target_sel) if s]
            tty_out.write(
                f"{RAIL}│{RESET}  {ACCENT}✓{RESET} {SUB}\"{text_val.strip() or 'chaz'}\" · {fonts[font_idx][1]} · {STYLES[style_idx][1]} · {PALETTES[palette_idx][1]}{RESET}\n"
            )
            if chosen_targets:
                tty_out.write(f"{RAIL}│{RESET}  {ACCENT}◼{RESET} {SUB}targets: {', '.join(chosen_targets)}{RESET}\n")
        tty_out.write(f"{RAIL}│{RESET}\n")
        tty_out.write("\033[?7h\033[?25h")
        tty_out.flush()
        tty_in.close()
        tty_out.close()

    if interrupted:
        return 130
    if not cancelled:
        art = render_font(text_val, fonts[font_idx][0], existing_art)
        result = {
            "text": text_val.strip() or "chaz",
            "font": fonts[font_idx][0],
            "style": STYLES[style_idx][0],
            "palette": PALETTES[palette_idx][0],
            "art": art,
            "about": target_sel[1],
            "screensaver": target_sel[0],
            "limine": target_sel[2],
            "plymouth": target_sel[3],
            "greetd": target_sel[4],
        }
        sys.stdout.write(json.dumps(result) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
