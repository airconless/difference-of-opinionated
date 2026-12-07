#!/usr/bin/env python3
"""Shared terminal theme, key reader, Clack confirm/spinner, and typo suggestion helpers (stdlib only).

Matches Nuxt CLI (`terminal-theme.ts`, `suggest.ts`) & Vite+ CLI conventions:
  - Respects NO_COLOR, FORCE_COLOR, TERM=dumb, and TTY detection
  - Adapts brand green/amber contrast for light terminals via COLORFGBG / TERM_THEME
  - Falls back cleanly from 24-bit truecolor to 256-color / basic ANSI
"""

import os
import re
import select
import subprocess
import sys
import termios
import time
import tty

_ANSI_RE = re.compile(r"\033\[[0-9;?]*[ -/]*[@-~]")


def clip_ansi(text: str, max_cols: int) -> str:
    """Truncate text containing ANSI CSI escapes to at most max_cols visible columns."""
    if max_cols <= 0:
        return ""
    out: list[str] = []
    vis = 0
    pos = 0
    truncated = False
    for m in _ANSI_RE.finditer(text):
        chunk = text[pos:m.start()]
        if chunk:
            rem = max_cols - vis
            if len(chunk) > rem:
                out.append(chunk[:rem])
                vis = max_cols
                truncated = True
                break
            out.append(chunk)
            vis += len(chunk)
        out.append(m.group(0))
        pos = m.end()
    if not truncated and pos < len(text):
        chunk = text[pos:]
        rem = max_cols - vis
        if len(chunk) > rem:
            out.append(chunk[:rem])
            truncated = True
        else:
            out.append(chunk)
    if truncated and RESET:
        out.append(RESET)
    return "".join(out)

LIGHT_INDICES = {7, 9, 10, 11, 12, 13, 14, 15}


def resolve_background() -> str:
    override = os.environ.get("TERM_THEME", "").strip().lower()
    if override in ("dark", "light"):
        return override
    colorfgbg = os.environ.get("COLORFGBG", "")
    if colorfgbg:
        last = colorfgbg.split(";")[-1].strip()
        if last.isdigit():
            return "light" if int(last) in LIGHT_INDICES else "dark"
    return "dark"


def color_level(is_tty: bool | None = None) -> int:
    """Return 0 (none), 1 (basic 16), 2 (256), or 3 (24-bit truecolor)."""
    if os.environ.get("NO_COLOR") or os.environ.get("TERM") == "dumb":
        return 0
    force = os.environ.get("FORCE_COLOR", "").strip().lower()
    if force in ("0", "false"):
        return 0
    if is_tty is None:
        is_tty = sys.stdout.isatty() or sys.stderr.isatty()
    if not force and not is_tty:
        return 0
    colorterm = os.environ.get("COLORTERM", "").lower()
    if colorterm in ("truecolor", "24bit"):
        return 3
    term = os.environ.get("TERM", "").lower()
    if "256color" in term or "kitty" in term or "ghostty" in term or "alacritty" in term or "foot" in term:
        return 3 if colorterm else 2
    return 1


def _fg(rgb: tuple[int, int, int], ansi256: int, basic: int, level: int) -> str:
    if level <= 0:
        return ""
    if level >= 3:
        r, g, b = rgb
        return f"\033[38;2;{r};{g};{b}m"
    if level == 2:
        return f"\033[38;5;{ansi256}m"
    return f"\033[{basic}m"


def _bg_fg(bg_rgb: tuple[int, int, int], fg_rgb: tuple[int, int, int], bg256: int, fg256: int, level: int) -> str:
    if level <= 0:
        return ""
    if level >= 3:
        br, bg, bb = bg_rgb
        fr, fg, fb = fg_rgb
        return f"\033[48;2;{br};{bg};{bb}m\033[38;2;{fr};{fg};{fb}m"
    if level == 2:
        return f"\033[48;5;{bg256}m\033[38;5;{fg256}m"
    return "\033[7m"


def build_palette(is_tty: bool | None = None) -> dict[str, str]:
    level = color_level(is_tty=is_tty)
    if level == 0:
        return {k: "" for k in ("ACCENT", "TEXT", "SUB", "RAIL", "WARN", "ERR", "BG_TAB", "BOLD", "RESET")}
    bg = resolve_background()
    if bg == "light":
        # High-contrast light-terminal palette (Nuxt terminal-theme.ts)
        return {
            "ACCENT": _fg((0, 145, 92), 29, 32, level),      # #00915C (>4:1 on white)
            "TEXT":   _fg((15, 23, 42), 16, 30, level),      # #0F172A
            "SUB":    _fg((71, 85, 105), 242, 90, level),    # #475569
            "RAIL":   _fg((148, 163, 184), 248, 90, level),  # #94A3B8
            "WARN":   _fg((138, 90, 0), 130, 33, level),     # #8A5A00
            "ERR":    _fg((190, 18, 60), 161, 31, level),    # #BE123C
            "BG_TAB": _bg_fg((0, 145, 92), (248, 250, 252), 29, 231, level),
            "BOLD":   "\033[1m",
            "RESET":  "\033[0m",
        }
    return {
        "ACCENT": _fg((0, 220, 130), 48, 32, level),         # #00DC82
        "TEXT":   _fg((248, 250, 252), 255, 37, level),      # #F8FAFC
        "SUB":    _fg((148, 163, 184), 247, 90, level),      # #94A3B8
        "RAIL":   _fg((71, 85, 105), 240, 90, level),        # #475569
        "WARN":   _fg((245, 158, 11), 214, 33, level),       # #F59E0B
        "ERR":    _fg((244, 63, 94), 204, 31, level),        # #F43F5E
        "BG_TAB": _bg_fg((0, 220, 130), (2, 4, 32), 48, 16, level),
        "BOLD":   "\033[1m",
        "RESET":  "\033[0m",
    }


_PALETTE = build_palette(is_tty=True)
ACCENT = _PALETTE["ACCENT"]
TEXT   = _PALETTE["TEXT"]
SUB    = _PALETTE["SUB"]
RAIL   = _PALETTE["RAIL"]
WARN   = _PALETTE["WARN"]
ERR    = _PALETTE["ERR"]
BG_TAB = _PALETTE["BG_TAB"]
BOLD   = _PALETTE["BOLD"]
RESET  = _PALETTE["RESET"]


def open_tty():
    """Open /dev/tty for interactive TUI I/O, or raise RuntimeError cleanly."""
    try:
        tty_in = open("/dev/tty", "rb", buffering=0)
        tty_out = open("/dev/tty", "w", encoding="utf-8")
        return tty_in, tty_out
    except OSError as exc:
        raise RuntimeError("No interactive terminal (/dev/tty) available") from exc


def read_key(fd: int) -> str:
    ch = os.read(fd, 1)
    if ch == b"\x1b":
        if select.select([fd], [], [], 0.03)[0]:
            seq = os.read(fd, 2)
            if seq == b"[A":
                return "UP"
            if seq == b"[B":
                return "DOWN"
            if seq == b"[C":
                return "RIGHT"
            if seq == b"[D":
                return "LEFT"
            if seq == b"[Z":
                return "SHIFT_TAB"
            return ""
        return "ESC"
    if ch in (b"\r", b"\n"):
        return "ENTER"
    if ch == b" ":
        return "SPACE"
    if ch == b"\t":
        return "TAB"
    if ch in (b"\x7f", b"\x08"):
        return "BACKSPACE"
    if ch == b"\x03":
        return "CTRL_C"
    return ch.decode("utf-8", errors="ignore")


def cmd_confirm(args: list[str]) -> int:
    prompt = args[0] if args else "Continue?"
    default_yes = (args[1].lower() != "false") if len(args) > 1 else True
    choice = default_yes

    try:
        tty_in, tty_out = open_tty()
    except RuntimeError:
        return 1

    fd = tty_in.fileno()
    old_attrs = termios.tcgetattr(fd)
    cancelled = False
    interrupted = False

    def render(first: bool = False) -> None:
        if not first:
            tty_out.write("\033[2A")
        tty_out.write("\033[?7l")
        if choice:
            yes_str = f"{ACCENT}●{RESET} {BOLD}{TEXT}Yes{RESET}"
            no_str = f"{SUB}○ No{RESET}"
        else:
            yes_str = f"{SUB}○ Yes{RESET}"
            no_str = f"{ACCENT}●{RESET} {BOLD}{TEXT}No{RESET}"
        tty_out.write(f"\r\033[2K{RAIL}│{RESET}  {yes_str}  {RAIL}/{RESET}  {no_str}\n")
        tty_out.write(f"\r\033[2K{RAIL}│{RESET}  {RAIL}←→ toggle · y/n · enter confirm · esc cancel{RESET}\n")
        tty_out.write("\033[?7h")
        tty_out.flush()

    try:
        tty_out.write(f"{ACCENT}◇  {RESET}{BOLD}{TEXT}{prompt}{RESET}\n")
        tty_out.write("\033[?25l")
        tty_out.flush()
        tty.setraw(fd)
        render(first=True)
        while True:
            key = read_key(fd)
            if key in ("LEFT", "RIGHT", "h", "l", "TAB", "SPACE"):
                choice = not choice
            elif key in ("y", "Y"):
                choice = True
                break
            elif key in ("n", "N"):
                choice = False
                break
            elif key == "ENTER":
                break
            elif key == "CTRL_C":
                cancelled = True
                interrupted = True
                choice = False
                break
            elif key in ("ESC", "q"):
                cancelled = True
                choice = False
                break
            render()
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old_attrs)
        tty_out.write("\033[2A\r\033[2K\n\r\033[2K\n\033[2A")
        if cancelled:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}cancelled{RESET}\n")
        elif choice:
            tty_out.write(f"{RAIL}│{RESET}  {ACCENT}✓{RESET} {SUB}Yes{RESET}\n")
        else:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}No{RESET}\n")
        tty_out.write("\033[?7h\033[?25h")
        tty_out.flush()
        tty_in.close()
        tty_out.close()

    if interrupted:
        return 130
    return 0 if (choice and not cancelled) else 1


def cmd_spin(args: list[str]) -> int:
    if "--" not in args:
        return 2
    sep = args.index("--")
    title = args[0] if sep > 0 else "Working..."
    cmd = args[sep + 1:]
    if not cmd:
        return 2

    interactive = sys.stdout.isatty() and not os.environ.get("CI") and color_level(True) > 0
    if not interactive:
        sys.stdout.write(f"{RAIL}│{RESET}  {SUB}{title}{RESET}\n")
        sys.stdout.flush()
        return subprocess.run(cmd).returncode

    frames = ("⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏")
    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    idx = 0
    sys.stdout.write("\033[?25l")
    try:
        while proc.poll() is None:
            frame = frames[idx % len(frames)]
            sys.stdout.write(f"\r\033[2K{RAIL}│{RESET}  {ACCENT}{frame}{RESET} {TEXT}{title}{RESET}")
            sys.stdout.flush()
            idx += 1
            time.sleep(0.08)
    except KeyboardInterrupt:
        proc.terminate()
        raise
    finally:
        sys.stdout.write("\r\033[2K\033[?25h")
        sys.stdout.flush()

    rc = proc.returncode
    err_out = proc.stderr.read() if proc.stderr else ""
    if rc != 0 and err_out:
        sys.stderr.write(err_out)
    return rc


def damerau_levenshtein(a: str, b: str) -> int:
    la, lb = len(a), len(b)
    d = [[0] * (lb + 1) for _ in range(la + 1)]
    for i in range(la + 1):
        d[i][0] = i
    for j in range(lb + 1):
        d[0][j] = j
    for i in range(1, la + 1):
        for j in range(1, lb + 1):
            cost = 0 if a[i - 1] == b[j - 1] else 1
            d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
            if i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1]:
                d[i][j] = min(d[i][j], d[i - 2][j - 2] + cost)
    return d[la][lb]


def cmd_suggest(args: list[str]) -> int:
    if len(args) < 2:
        return 0
    query = args[0].lower()
    candidates = args[1:]
    if not query or query in (c.lower() for c in candidates):
        return 0

    # Unique prefix match (Nuxt suggest.ts policy)
    prefix_matches = [c for c in candidates if c.lower().startswith(query)]
    if len(prefix_matches) == 1:
        sys.stdout.write(prefix_matches[0] + "\n")
        return 0

    tolerance = 1 if len(query) <= 4 else 2
    best = None
    best_dist = 999
    tied = False
    for cand in candidates:
        dist = damerau_levenshtein(query, cand.lower())
        if dist < best_dist:
            best_dist = dist
            best = cand
            tied = False
        elif dist == best_dist:
            tied = True

    if best is not None and best_dist <= tolerance and not tied:
        sys.stdout.write(best + "\n")
    return 0


def main() -> int:
    if len(sys.argv) < 2:
        return 0
    sub = sys.argv[1]
    rest = sys.argv[2:]
    if sub == "confirm":
        return cmd_confirm(rest)
    if sub == "spin":
        return cmd_spin(rest)
    if sub == "suggest":
        return cmd_suggest(rest)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
