#!/usr/bin/env python3
"""Minimal Clack/Nuxt-style multi-select picker (stdlib only).

Controls:
  Space / x / Tab  Toggle item
  Up / Down / j / k Move cursor
  a                Toggle all
  Enter            Confirm
  Esc / q / Ctrl+C Cancel (empty selection)
"""

import os
import sys
import termios
import tty
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from tui import ACCENT, BOLD, RAIL, RESET, SUB, TEXT, clip_ansi, open_tty, read_key


def main() -> int:
    # Args: [--single] <header> <selected_csv> <opt1> <opt2> ...
    args = sys.argv[1:]
    single = False
    if args and args[0] == "--single":
        single = True
        args = args[1:]

    if len(args) < 3:
        return 0

    header = args[0]
    selected_csv = args[1]
    raw_options = args[2:]

    # Support optional "!heading!" / "!disabled!" prefixes and "Label::hint" format
    options = []
    hints = []
    disabled = []
    headings = []
    for raw in raw_options:
        is_dis = False
        is_hdr = False
        if raw.startswith("!heading!"):
            is_dis = True
            is_hdr = True
            raw = raw[len("!heading!"):]
        elif raw.startswith("!disabled!"):
            is_dis = True
            raw = raw[len("!disabled!"):]
        if "::" in raw:
            label, hint = raw.split("::", 1)
            options.append(label)
            hints.append(hint)
        else:
            options.append(raw)
            hints.append("")
        disabled.append(is_dis)
        headings.append(is_hdr)

    preselected = set(selected_csv.split(",")) if selected_csv else set()
    selected = [
        (not is_dis) and (opt in preselected or raw in preselected)
        for opt, raw, is_dis in zip(options, raw_options, disabled)
    ]
    cursor = 0
    while cursor < len(options) and headings[cursor]:
        cursor += 1
    if cursor >= len(options):
        cursor = 0
    if single and preselected:
        for i, is_sel in enumerate(selected):
            if is_sel:
                cursor = i
                break

    try:
        tty_in, tty_out = open_tty()
    except RuntimeError as exc:
        sys.stderr.write(f"error: {exc}\n")
        return 2
    fd = tty_in.fileno()
    old_attrs = termios.tcgetattr(fd)

    # Scrollable viewport so long lists never overflow small terminals
    try:
        term_rows = os.get_terminal_size(fd).lines
    except OSError:
        term_rows = 24
    max_visible = min(len(options), max(8, min(16, term_rows - 12)))
    scroll = 0
    total_lines = max_visible + 1  # visible items + help footer

    def adjust_scroll() -> None:
        nonlocal scroll
        if cursor < scroll:
            scroll = cursor
        elif cursor >= scroll + max_visible:
            scroll = cursor - max_visible + 1

    def render(first: bool = False) -> None:
        adjust_scroll()
        try:
            max_w = max(20, os.get_terminal_size(fd).columns - 1)
        except OSError:
            max_w = 79
        if not first:
            tty_out.write(f"\033[{total_lines}A")
        tty_out.write("\033[?7l")
        end = scroll + max_visible
        for i in range(scroll, end):
            opt = options[i]
            if headings[i]:
                line = clip_ansi(f"{RAIL}│{RESET}  {BOLD}{SUB}── {opt} ──{RESET}", max_w)
                tty_out.write(f"\r\033[2K{line}\n")
                continue
            is_cur = (i == cursor)
            is_sel = selected[i]
            is_dis = disabled[i]
            pointer = f"{ACCENT}› {RESET}" if is_cur else "  "
            if is_dis:
                box = f"{RAIL}–{RESET}"
                label_color = SUB if is_cur else RAIL
            elif single:
                box = f"{ACCENT}●{RESET}" if is_cur else f"{SUB}○{RESET}"
                label_color = f"{BOLD}{TEXT}" if is_cur else SUB
            else:
                box = f"{ACCENT}◼{RESET}" if is_sel else f"{SUB}◻{RESET}"
                label_color = f"{BOLD}{TEXT}" if is_cur else (ACCENT if is_sel else SUB)
            hint_color = SUB if is_dis else TEXT
            hint_str = f"  {hint_color}{hints[i]}{RESET}" if (is_cur and hints[i]) else ""
            line = clip_ansi(f"{RAIL}│{RESET}  {pointer}{box} {label_color}{opt}{RESET}{hint_str}", max_w)
            tty_out.write(f"\r\033[2K{line}\n")
        pos_info = f" · {cursor + 1}/{len(options)}" if len(options) > max_visible else ""
        footer = (
            f"↑↓ navigate · enter select · esc cancel{pos_info}"
            if single
            else f"space toggle · ↑↓ navigate · a all · enter confirm · esc skip{pos_info}"
        )
        footer_line = clip_ansi(f"{RAIL}│{RESET}  {RAIL}{footer}{RESET}", max_w)
        tty_out.write(f"\r\033[2K{footer_line}\n")
        tty_out.write("\033[J\033[?7h")
        tty_out.flush()

    cancelled = False
    interrupted = False
    try:
        tty_out.write(f"{ACCENT}◇  {RESET}{BOLD}{TEXT}{header}{RESET}\n")
        tty_out.write("\033[?25l")  # hide cursor
        tty_out.flush()
        tty.setraw(fd)
        render(first=True)

        def move_cursor(step: int) -> None:
            nonlocal cursor
            for _ in range(len(options)):
                cursor = (cursor + step) % len(options)
                if not headings[cursor]:
                    return

        while True:
            key = read_key(fd)
            if key in ("UP", "k"):
                move_cursor(-1)
            elif key in ("DOWN", "j"):
                move_cursor(1)
            elif not single and key in ("SPACE", "TAB", "x"):
                if not disabled[cursor]:
                    selected[cursor] = not selected[cursor]
            elif not single and key == "a":
                enabled_indices = [i for i, d in enumerate(disabled) if not d]
                target = not all(selected[i] for i in enabled_indices)
                for i in enabled_indices:
                    selected[i] = target
            elif key == "ENTER":
                if single:
                    if disabled[cursor]:
                        continue
                    selected = [i == cursor for i in range(len(options))]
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
        # Clear interactive list and leave a clean Clack-style summary
        tty_out.write(f"\033[{total_lines}A")
        for _ in range(total_lines):
            tty_out.write("\r\033[2K\n")
        tty_out.write(f"\033[{total_lines}A")
        if interrupted:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}cancelled{RESET}\n")
        elif cancelled:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}skipped{RESET}\n")
        else:
            picked = [opt for opt, sel in zip(options, selected) if sel]
            if picked:
                icon = "●" if single else "◼"
                for opt in picked:
                    tty_out.write(f"{RAIL}│{RESET}  {ACCENT}{icon}{RESET} {SUB}{opt}{RESET}\n")
            else:
                tty_out.write(f"{RAIL}│{RESET}  {SUB}none selected{RESET}\n")
        tty_out.write(f"{RAIL}│{RESET}\n")
        tty_out.write("\033[?7h\033[?25h")  # restore line wrap & cursor
        tty_out.flush()
        tty_in.close()
        tty_out.close()

    if interrupted:
        return 130
    if not cancelled:
        for opt, sel in zip(options, selected):
            if sel:
                sys.stdout.write(opt + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
