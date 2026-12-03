#!/usr/bin/env python3
"""Write Hyprland/Input tweaks into fenced Lua blocks in dotfiles/hypr/{looknfeel,input}.lua
without touching any hand-written Lua outside the fences (Omaland-style).
"""

import json
import re
import sys
from pathlib import Path

BEGIN = "-- BEGIN difference-of-opinionated"
END = "-- END difference-of-opinionated"


def lua_val(v) -> str:
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return f'"{v}"'
    return str(v)


def nest_dict(flat: dict) -> dict:
    tree: dict = {}
    for key, val in flat.items():
        parts = key.split(".")
        cur = tree
        for p in parts[:-1]:
            cur = cur.setdefault(p, {})
        cur[parts[-1]] = val
    return tree


def render_lua_table(tree: dict, indent: int = 2) -> str:
    pad = " " * indent
    lines = []
    for k, v in tree.items():
        if isinstance(v, dict):
            lines.append(f"{pad}{k} = {{")
            lines.append(render_lua_table(v, indent + 2))
            lines.append(f"{pad}}},")
        else:
            lines.append(f"{pad}{k} = {lua_val(v)},")
    return "\n".join(lines)


def update_fenced_block(path: Path, body: str) -> None:
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    block = f"{BEGIN}\n{body}\n{END}" if body.strip() else ""
    pattern = re.compile(rf"(?m)^{re.escape(BEGIN)}[\s\S]*?^{re.escape(END)}\n?")
    if pattern.search(text):
        new_text = pattern.sub((block + "\n") if block else "", text, count=1)
    elif block:
        sep = "\n\n" if text and not text.endswith("\n\n") else ("\n" if text and not text.endswith("\n") else "")
        new_text = f"{text}{sep}{block}\n"
    else:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(new_text, encoding="utf-8")


KEYBINDING_SNIPPETS = {
    "swap_space_launcher": (
        '-- Swap Super+Space (Apps) and Super+Alt+Space (Omarchy menu) + 3-finger swipe down\n'
        'o.rebind("SUPER + SPACE", "Apps", { ipc = "omarchy.dock.apps" })\n'
        'o.rebind("SUPER + ALT + SPACE", "Omarchy menu", { menu = "root" })\n'
        'hl.gesture({ fingers = 3, direction = "down", action = "unset" })\n'
        'hl.gesture({ fingers = 3, direction = "down", action = function() hl.exec_cmd("omarchy-shell omarchy.dock apps") end })'
    ),
    "super_arrows_workspaces": (
        '-- Super+Left/Right switches workspaces (like Windows/macOS virtual desktops)\n'
        'o.rebind("SUPER + LEFT", "Previous workspace", hl.dsp.focus({ workspace = "e-1" }))\n'
        'o.rebind("SUPER + RIGHT", "Next workspace", hl.dsp.focus({ workspace = "e+1" }))'
    ),
    "vim_hjkl_focus": (
        '-- Vim Super+HJKL window focus & Super+Shift+HJKL window swap\n'
        'o.rebind("SUPER + H", "Focus left window", hl.dsp.focus({ direction = "l" }))\n'
        'o.rebind("SUPER + J", "Focus below window", hl.dsp.focus({ direction = "d" }))\n'
        'o.rebind("SUPER + K", "Focus above window", hl.dsp.focus({ direction = "u" }))\n'
        'o.rebind("SUPER + L", "Focus right window", hl.dsp.focus({ direction = "r" }))\n'
        'o.rebind("SUPER + SHIFT + H", "Swap window left", hl.dsp.window.swap({ direction = "l" }))\n'
        'o.rebind("SUPER + SHIFT + J", "Swap window down", hl.dsp.window.swap({ direction = "d" }))\n'
        'o.rebind("SUPER + SHIFT + K", "Swap window up", hl.dsp.window.swap({ direction = "u" }))\n'
        'o.rebind("SUPER + SHIFT + L", "Swap window right", hl.dsp.window.swap({ direction = "r" }))'
    ),
    "super_q_only_close": (
        '-- Close window with Super+Q only (unbind Super+W)\n'
        'hl.unbind("SUPER + W")'
    ),
    "super_e_files": (
        '-- Super+E opens file manager\n'
        'o.rebind("SUPER + E", "File manager", { omarchy = "files" })'
    ),
    "super_l_lock": (
        '-- Super+L locks screen\n'
        'o.rebind("SUPER + L", "Lock system", "omarchy-system-lock")'
    ),
}


def main() -> int:
    if len(sys.argv) < 3:
        return 1
    repo_dir = Path(sys.argv[1])
    tweaks = json.loads(sys.argv[2]) if sys.argv[2] else {}
    keybindings = json.loads(sys.argv[3]) if len(sys.argv) > 3 and sys.argv[3] else []

    if keybindings:
        kb_parts = [KEYBINDING_SNIPPETS[k] for k in keybindings if k in KEYBINDING_SNIPPETS]
        if kb_parts:
            update_fenced_block(repo_dir / "dotfiles/hypr/bindings.lua", "\n\n".join(kb_parts))

    if not tweaks:
        return 0

    look_flat = {k: v for k, v in tweaks.items() if k.startswith(("general.", "decoration.", "animations."))}
    input_flat = {k: v for k, v in tweaks.items() if k.startswith("input.")}
    rev_gestures = tweaks.get("gestures.reverse_horizontal")

    if look_flat:
        body = "hl.config({\n" + render_lua_table(nest_dict(look_flat)) + "\n})"
        update_fenced_block(repo_dir / "dotfiles/hypr/looknfeel.lua", body)

    input_parts = []
    if input_flat:
        input_parts.append("hl.config({\n" + render_lua_table(nest_dict(input_flat)) + "\n})")
    if rev_gestures is True:
        input_parts.append(
            'hl.gesture({ fingers = 3, direction = "left", action = "unset" })\n'
            'hl.gesture({ fingers = 3, direction = "right", action = "unset" })\n'
            'hl.gesture({ fingers = 3, direction = "left", action = function() hl.dispatch(hl.dsp.focus({ workspace = "r+1" })) end })\n'
            'hl.gesture({ fingers = 3, direction = "right", action = function() hl.dispatch(hl.dsp.focus({ workspace = "r-1" })) end })\n'
            'hl.gesture({ fingers = 4, direction = "left", action = "unset" })\n'
            'hl.gesture({ fingers = 4, direction = "right", action = "unset" })\n'
            'hl.gesture({ fingers = 4, direction = "left", action = function() hl.dispatch(hl.dsp.window.move({ workspace = "r+1" })) end })\n'
            'hl.gesture({ fingers = 4, direction = "right", action = function() hl.dispatch(hl.dsp.window.move({ workspace = "r-1" })) end })'
        )
    elif rev_gestures is False:
        input_parts.append(
            'hl.gesture({ fingers = 3, direction = "left", action = "unset" })\n'
            'hl.gesture({ fingers = 3, direction = "right", action = "unset" })\n'
            'hl.gesture({ fingers = 3, direction = "left", action = function() hl.dispatch(hl.dsp.focus({ workspace = "r-1" })) end })\n'
            'hl.gesture({ fingers = 3, direction = "right", action = function() hl.dispatch(hl.dsp.focus({ workspace = "r+1" })) end })\n'
            'hl.gesture({ fingers = 4, direction = "left", action = "unset" })\n'
            'hl.gesture({ fingers = 4, direction = "right", action = "unset" })\n'
            'hl.gesture({ fingers = 4, direction = "left", action = function() hl.dispatch(hl.dsp.window.move({ workspace = "r-1" })) end })\n'
            'hl.gesture({ fingers = 4, direction = "right", action = function() hl.dispatch(hl.dsp.window.move({ workspace = "r+1" })) end })'
        )

    if input_parts:
        update_fenced_block(repo_dir / "dotfiles/hypr/input.lua", "\n\n".join(input_parts))

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
