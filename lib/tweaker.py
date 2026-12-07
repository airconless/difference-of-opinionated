#!/usr/bin/env python3
"""Omaland-inspired interactive Hyprland & Input live tweaker (stdlib only).

Controls:
  Up / Down / k / j    Move between rows
  Left / Right / h / l Adjust slider / cycle option (live preview via hyprctl eval)
  Tab / Shift+Tab      Switch section tab
  Space                Toggle boolean
  Backspace            Reset current row to initial value
  Enter                Confirm & output changed tweaks as JSON on stdout
  Esc / q / Ctrl+C     Cancel & revert live preview via hyprctl reload
"""

from concurrent.futures import ThreadPoolExecutor
import json
import os
import subprocess
import sys
import termios
import tty
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from tui import ACCENT, BG_TAB, BOLD, RAIL, RESET, SUB, TEXT, WARN, clip_ansi, open_tty, read_key

SECTIONS = [
    {
        "name": "Windows",
        "items": [
            {"key": "general.gaps_out", "label": "Gaps around border", "desc": "gaps around the border of a window", "type": "int", "min": 0, "max": 60, "step": 2, "unit": "px", "opt": "general:gaps_out", "default": 10},
            {"key": "general.gaps_in", "label": "Gaps inbetween windows", "type": "int", "min": 0, "max": 40, "step": 1, "unit": "px", "opt": "general:gaps_in", "default": 5},
            {"key": "general.border_size", "label": "Border width", "type": "int", "min": 0, "max": 6, "step": 1, "unit": "px", "opt": "general:border_size", "default": 2},
            {
                "key": "general.layout",
                "label": "Layout",
                "type": "enum",
                "choices": ["dwindle", "master", "scrolling"],
                "choice_desc": {
                    "dwindle": "splits each new window in half",
                    "master": "one main window with stacked side windows",
                    "scrolling": "niri-style horizontal scrolling columns",
                },
                "opt": "general:layout",
                "default": "dwindle",
            },
        ],
    },
    {
        "name": "Corners & Opacity",
        "items": [
            {"key": "decoration.active_opacity", "label": "Active opacity", "type": "float", "min": 0.50, "max": 1.00, "step": 0.02, "opt": "decoration:active_opacity", "default": 1.0},
            {"key": "decoration.inactive_opacity", "label": "Inactive opacity", "type": "float", "min": 0.50, "max": 1.00, "step": 0.02, "opt": "decoration:inactive_opacity", "default": 1.0},
            {"key": "decoration.rounding", "label": "Corner rounding", "type": "int", "min": 0, "max": 24, "step": 1, "unit": "px", "opt": "decoration:rounding", "default": 0},
            {"key": "decoration.dim_inactive", "label": "Dim unfocused", "type": "bool", "opt": "decoration:dim_inactive", "default": False},
            {"key": "decoration.dim_strength", "label": "Dim strength", "type": "float", "min": 0.00, "max": 0.50, "step": 0.05, "opt": "decoration:dim_strength", "default": 0.15},
        ],
    },
    {
        "name": "Effects",
        "items": [
            {"key": "decoration.blur.enabled", "label": "Blur", "type": "bool", "opt": "decoration:blur:enabled", "default": True},
            {"key": "decoration.blur.size", "label": "Blur size", "type": "int", "min": 1, "max": 16, "step": 1, "unit": "px", "opt": "decoration:blur:size", "default": 3},
            {"key": "decoration.blur.passes", "label": "Blur passes", "type": "int", "min": 1, "max": 6, "step": 1, "unit": "", "opt": "decoration:blur:passes", "default": 1},
            {"key": "decoration.shadow.enabled", "label": "Shadows", "type": "bool", "opt": "decoration:shadow:enabled", "default": True},
            {"key": "animations.enabled", "label": "Animations", "type": "bool", "opt": "animations:enabled", "default": True},
        ],
    },
    {
        "name": "Input & Touchpad",
        "items": [
            {"key": "input.touchpad.natural_scroll", "label": "Natural scroll", "type": "bool", "opt": "input:touchpad:natural_scroll", "default": True},
            {"key": "gestures.reverse_horizontal", "label": "Reverse 3/4-finger swipes", "type": "bool", "opt": None, "default": True},
            {"key": "input.touchpad.scroll_factor", "label": "Touchpad scroll speed", "type": "float", "min": 0.1, "max": 2.0, "step": 0.1, "opt": "input:touchpad:scroll_factor", "default": 0.4},
            {"key": "input.repeat_rate", "label": "Key repeat rate", "type": "int", "min": 20, "max": 80, "step": 5, "unit": "/s", "opt": "input:repeat_rate", "default": 40},
        ],
    },
]


def query_hypr_option(opt_name: str, typ: str, fallback):
    if not opt_name:
        return fallback
    try:
        res = subprocess.run(
            ["hyprctl", "getoption", opt_name, "-j"],
            capture_output=True, text=True, timeout=1.5,
        )
        if res.returncode != 0:
            return fallback
        data = json.loads(res.stdout)
        if typ == "bool":
            if "bool" in data:
                return bool(data["bool"])
            if "int" in data:
                return bool(data["int"])
        elif typ == "int":
            if "int" in data:
                return int(data["int"])
            if "css" in data:
                first = str(data["css"]).strip().split()[0]
                return int(first)
        elif typ == "float":
            if "float" in data:
                return round(float(data["float"]), 2)
        elif typ == "enum":
            if "str" in data:
                return str(data["str"]).strip()
    except Exception:
        pass
    return fallback


def lua_nested_expr(key: str, val) -> str:
    parts = key.split(".")
    if isinstance(val, bool):
        v = "true" if val else "false"
    elif isinstance(val, str):
        v = f'"{val}"'
    else:
        v = str(val)
    expr = v
    for part in reversed(parts):
        expr = f"{{ {part} = {expr} }}"
    return f"hl.config({expr})"


def preview_live(item: dict, val) -> None:
    if not item.get("opt"):
        return
    try:
        subprocess.run(
            ["hyprctl", "eval", lua_nested_expr(item["key"], val)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=1.5,
        )
    except Exception:
        pass


def revert_live() -> None:
    try:
        subprocess.run(
            ["hyprctl", "reload"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3,
        )
    except Exception:
        pass


def format_control(item: dict, val, is_cur: bool) -> str:
    typ = item["type"]
    if typ == "bool":
        if val:
            return f"{ACCENT}● ON {RESET}"
        return f"{SUB}○ OFF{RESET}"
    if typ == "enum":
        choices = item["choices"]
        parts = []
        for c in choices:
            if c == val:
                parts.append(f"{ACCENT}{BOLD}{c}{RESET}")
            else:
                parts.append(f"{RAIL}{c}{RESET}")
        return " · ".join(parts)

    # Numeric slider
    lo, hi = item["min"], item["max"]
    ratio = 0.0 if hi == lo else max(0.0, min(1.0, (val - lo) / (hi - lo)))
    width = 16
    filled = int(round(ratio * width))
    bar_on = f"{ACCENT if is_cur else SUB}{'━' * filled}{RESET}"
    knob = f"{TEXT if is_cur else SUB}●{RESET}"
    bar_off = f"{RAIL}{'─' * max(0, width - filled)}{RESET}"
    unit = item.get("unit", "")
    val_str = f"{val:.2f}" if typ == "float" else f"{val}{unit}"
    return f"{bar_on}{knob}{bar_off}  {TEXT if is_cur else SUB}{val_str}{RESET}"


def main() -> int:
    # Optional arg: JSON object of saved overrides from rice.toml
    saved_overrides = {}
    if len(sys.argv) > 1 and sys.argv[1]:
        try:
            saved_overrides = json.loads(sys.argv[1])
        except Exception:
            pass

    all_items = [item for sec in SECTIONS for item in sec["items"]]
    initial = {}
    current = {}
    with ThreadPoolExecutor(max_workers=8) as pool:
        futures = [
            (item["key"], pool.submit(query_hypr_option, item["opt"], item["type"], item["default"]))
            for item in all_items
        ]
        for k, fut in futures:
            live_val = fut.result()
            initial[k] = live_val
            current[k] = saved_overrides.get(k, live_val)

    sec_idx = 0
    row_idx = 0
    dirty_preview = False

    max_rows = max(len(s["items"]) for s in SECTIONS)
    # 1 tab bar + 1 spacer + max_rows + 1 help footer
    total_lines = max_rows + 3

    try:
        tty_in, tty_out = open_tty()
    except RuntimeError as exc:
        sys.stderr.write(f"error: {exc}\n")
        return 2
    fd = tty_in.fileno()
    old_attrs = termios.tcgetattr(fd)

    def get_cols() -> int:
        try:
            return max(20, os.get_terminal_size(fd).columns)
        except OSError:
            return 80

    def render(first: bool = False) -> None:
        if not first:
            tty_out.write(f"\033[{total_lines}A")

        term_cols = get_cols()
        max_w = term_cols - 1

        # Disable line wrap AND clip every line to terminal width so no line can ever wrap/duplicate
        tty_out.write("\033[?7l")

        # Tab strip
        tabs = []
        for idx, s in enumerate(SECTIONS):
            if idx == sec_idx:
                tabs.append(f"{BG_TAB}{BOLD} {s['name']} {RESET}")
            else:
                tabs.append(f"{SUB} {s['name']} {RESET}")
        tab_sep = " " if term_cols >= 66 else ""
        tab_line = clip_ansi(f"{RAIL}│{RESET}  " + tab_sep.join(tabs), max_w)
        tty_out.write(f"\r\033[2K{tab_line}\n")
        tty_out.write(f"\r\033[2K{RAIL}│{RESET}\n")

        items = SECTIONS[sec_idx]["items"]
        for i in range(max_rows):
            if i < len(items):
                item = items[i]
                k = item["key"]
                val = current[k]
                is_cur = (i == row_idx)
                changed = (val != initial[k])
                pointer = f"{ACCENT}› {RESET}" if is_cur else "  "
                dot = f"{WARN}*{RESET} " if changed else "  "
                lbl_col = f"{BOLD}{TEXT}" if is_cur else SUB
                ctrl = format_control(item, val, is_cur)
                hint = ""
                if is_cur:
                    if item.get("choice_desc") and val in item["choice_desc"]:
                        hint = f"  {TEXT}{item['choice_desc'][val]}{RESET}"
                    elif item.get("desc"):
                        hint = f"  {TEXT}{item['desc']}{RESET}"
                row_line = clip_ansi(
                    f"{RAIL}│{RESET}  {pointer}{dot}{lbl_col}{item['label']:<26}{RESET} {ctrl}{hint}",
                    max_w,
                )
                tty_out.write(f"\r\033[2K{row_line}\n")
            else:
                tty_out.write(f"\r\033[2K{RAIL}│{RESET}\n")

        enter_hint = "enter continue" if sec_idx == len(SECTIONS) - 1 else "enter next tab"
        footer = f"←→ adjust · ↑↓ row · tab section · bksp reset · {enter_hint} · esc cancel"
        if term_cols < 82:
            footer = f"←→ adjust · ↑↓ row · {enter_hint} · esc cancel"
        footer_line = clip_ansi(f"{RAIL}│{RESET}  {RAIL}{footer}{RESET}", max_w)
        tty_out.write(f"\r\033[2K{footer_line}\n")
        tty_out.write("\033[J\033[?7h")
        tty_out.flush()

    cancelled = False
    interrupted = False
    try:
        hdr = clip_ansi(
            f"{ACCENT}◇  {RESET}{BOLD}{TEXT}Hyprland & Input{RESET}  {SUB}live preview, press Super+Enter to see with multiple windows{RESET}",
            get_cols() - 1,
        )
        tty_out.write(f"{hdr}\n")
        tty_out.write("\033[?25l")
        tty_out.flush()
        tty.setraw(fd)
        render(first=True)

        while True:
            items = SECTIONS[sec_idx]["items"]
            key = read_key(fd)
            if key in ("UP", "k"):
                row_idx = (row_idx - 1) % len(items)
            elif key in ("DOWN", "j"):
                row_idx = (row_idx + 1) % len(items)
            elif key == "TAB":
                sec_idx = (sec_idx + 1) % len(SECTIONS)
                row_idx = min(row_idx, len(SECTIONS[sec_idx]["items"]) - 1)
            elif key == "SHIFT_TAB":
                sec_idx = (sec_idx - 1) % len(SECTIONS)
                row_idx = min(row_idx, len(SECTIONS[sec_idx]["items"]) - 1)
            elif key in ("LEFT", "h", "RIGHT", "l", "SPACE"):
                item = items[row_idx]
                k = item["key"]
                typ = item["type"]
                delta = -1 if key in ("LEFT", "h") else 1
                if typ == "bool":
                    current[k] = not current[k]
                elif typ == "enum":
                    choices = item["choices"]
                    idx = choices.index(current[k]) if current[k] in choices else 0
                    current[k] = choices[(idx + delta) % len(choices)]
                elif typ == "int" and key != "SPACE":
                    current[k] = max(item["min"], min(item["max"], current[k] + delta * item["step"]))
                elif typ == "float" and key != "SPACE":
                    val = round(current[k] + delta * item["step"], 2)
                    current[k] = max(item["min"], min(item["max"], val))
                preview_live(item, current[k])
                dirty_preview = True
            elif key == "BACKSPACE":
                item = items[row_idx]
                k = item["key"]
                current[k] = initial[k]
                preview_live(item, current[k])
            elif key == "ENTER":
                if sec_idx < len(SECTIONS) - 1:
                    sec_idx += 1
                    row_idx = 0
                else:
                    break
            elif key == "CTRL_C":
                cancelled = True
                interrupted = True
                break
            elif key in ("ESC", "q"):
                cancelled = True
                break
            render()
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old_attrs)
        tty_out.write(f"\033[{total_lines}A\r\033[J")
        changes = {k: v for k, v in current.items() if v != initial[k]}
        if cancelled:
            if dirty_preview:
                revert_live()
            tty_out.write(f"{RAIL}│{RESET}  {SUB}cancelled (reverted live preview){RESET}\n")
        elif changes:
            for k, v in changes.items():
                tty_out.write(f"{RAIL}│{RESET}  {ACCENT}✓{RESET} {SUB}{k} = {v}{RESET}\n")
        else:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}kept current settings{RESET}\n")
        tty_out.write(f"{RAIL}│{RESET}\n")
        tty_out.write("\033[?7h\033[?25h")
        tty_out.flush()
        tty_in.close()
        tty_out.close()

    if interrupted:
        return 130
    if not cancelled:
        changes = {k: v for k, v in current.items() if v != initial[k]}
        sys.stdout.write(json.dumps(changes) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
