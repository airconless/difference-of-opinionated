#!/usr/bin/env python3
"""Tabbed interactive Defaults & Keybindings picker (Terminal, Browser, Editor, Files, Dock, Keybindings).
Plan-aware: includes apps queued for installation in $PLAN_FILE (tagged 'will install')
and excludes apps queued for removal.

Controls:
  Up / Down / k / j          Move selection in current tab
  Left / Right / Tab         Switch tab
  Space                      Toggle option (on Keybindings tab)
  Enter                      Next tab (and save & continue on the last tab)
  Esc / q / Ctrl+C           Cancel (keep current defaults)
"""

from concurrent.futures import ThreadPoolExecutor
import json
import os
import subprocess
import sys
import termios
import tomllib
import tty
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from tui import ACCENT, BG_TAB, BOLD, RAIL, RESET, SUB, TEXT, WARN, clip_ansi, open_tty, read_key

KEYBINDING_PRESETS = [
    {
        "value": "swap_space_launcher",
        "label": "Swap Super+Space ↔ Super+Alt+Space",
        "hint": "Super+Space & 3-finger down open Apps; Super+Alt+Space opens Omarchy menu",
    },
    {
        "value": "super_arrows_workspaces",
        "label": "Super + Left/Right switches workspaces",
        "hint": "switch workspaces like Windows/macOS virtual desktops",
    },
    {
        "value": "vim_hjkl_focus",
        "label": "Vim Super + H/J/K/L window focus",
        "hint": "Super+HJKL focuses windows; Super+Shift+HJKL swaps them",
    },
    {
        "value": "super_q_only_close",
        "label": "Close window with Super+Q only",
        "hint": "unbind Super+W so accidental presses don't close windows",
    },
    {
        "value": "super_e_files",
        "label": "Super+E opens file manager",
        "hint": "classic Windows/Linux shortcut for Files",
    },
    {
        "value": "super_l_lock",
        "label": "Super+L locks screen",
        "hint": "lock screen with Super+L instead of Super+Ctrl+L",
    },
]


def run_out(cmd: list[str]) -> str:
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=2.5)
        return r.stdout.strip() if r.returncode == 0 else ""
    except Exception:
        return ""


def get_installed_pkgs() -> set[str]:
    cached = os.environ.get("INSTALLED_PKGS_FILE", "")
    if cached:
        p = Path(cached)
        if p.is_file() and p.stat().st_size > 0:
            return set(p.read_text(encoding="utf-8").splitlines())
    out = run_out(["pacman", "-Qq"])
    return set(out.splitlines()) if out else set()


def load_json_file(path: str) -> dict:
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except Exception:
        return {}


def load_saved_defaults() -> dict[str, str]:
    env_cfg = os.environ.get("CONFIG_FILE", "")
    cfg_path = Path(env_cfg) if env_cfg else Path(__file__).resolve().parent.parent / "rice.toml"
    try:
        with cfg_path.open("rb") as f:
            data = tomllib.load(f)
        raw = data.get("defaults", {})
        return {k: str(v) for k, v in raw.items() if v}
    except Exception:
        return {}


def normalize_editor(val: str) -> str:
    low = val.strip().lower()
    if low == "zeditor":
        return "zed"
    return low


def file_manager_synced(fm: str) -> bool:
    """Return True if the folio shim and FileChooser portal already match `fm`."""
    home = Path.home()
    shim = home / ".local/bin/folio"
    strata_portal = home / ".local/share/xdg-desktop-portal/portals/strata.portal"
    portal_cfg = Path(os.environ.get("XDG_CONFIG_HOME", home / ".config")) / "xdg-desktop-portal/hyprland-portals.conf"
    cur_portal = ""
    try:
        for line in portal_cfg.read_text(encoding="utf-8").splitlines():
            if line.startswith("org.freedesktop.impl.portal.FileChooser="):
                cur_portal = line.split("=", 1)[1].strip()
                break
    except Exception:
        pass
    shim_text = ""
    try:
        if shim.is_file() and os.access(shim, os.X_OK):
            shim_text = shim.read_text(encoding="utf-8")
    except Exception:
        pass
    fm = fm.lower()
    if fm == "strata":
        return f"exec strata " in shim_text and strata_portal.is_file() and cur_portal.startswith("strata")
    if fm == "flea":
        return f"exec flea " in shim_text and not strata_portal.is_file() and cur_portal.startswith("flea")
    if fm == "nautilus":
        return f"exec nautilus " in shim_text and not strata_portal.is_file() and cur_portal == "gtk"
    return not shim.exists() and not strata_portal.is_file() and cur_portal.startswith("folio")


def build_tabs(plan: dict, installed: set[str], saved_kb: set[str], saved_defaults: dict[str, str] | None = None) -> list[dict]:
    saved_defaults = saved_defaults or {}
    drop_pkgs = set(plan.get("clean", {}).get("pkgs", []))
    add_pkgs = set(plan.get("apps", {}).get("install", [])) | set(plan.get("apps", {}).get("aur", []))
    curated = set(plan.get("apps", {}).get("curated", []))

    def status_for(pkg_names: list[str], curated_match: str = "") -> str | None:
        if curated_match and curated_match in curated:
            return "planned"
        for p in pkg_names:
            if p in add_pkgs:
                return "planned"
        for p in pkg_names:
            if p in installed and p not in drop_pkgs:
                return "installed"
        return None

    def make_options(specs: list[tuple[str, str, list[str], str]], current_val: str) -> list[dict]:
        opts = []
        for val, label, pkgs, cur_str in specs:
            st = status_for(pkgs, cur_str)
            if st is None and val.lower() != current_val.lower():
                continue
            hint = "will install" if st == "planned" else ("current" if val.lower() == current_val.lower() else "")
            opts.append({"value": val, "label": label, "hint": hint})
        return opts

    with ThreadPoolExecutor(max_workers=5) as pool:
        f_term = pool.submit(run_out, ["omarchy", "default", "terminal"])
        f_browser = pool.submit(run_out, ["omarchy", "default", "browser"])
        f_editor = pool.submit(run_out, ["omarchy", "default", "editor"])
        f_fm = pool.submit(run_out, ["xdg-mime", "query", "default", "inode/directory"])
        f_dock = pool.submit(run_out, ["omarchy", "dock", "visibility"])
        cur_term = f_term.result() or "ghostty"
        cur_browser = f_browser.result() or "chromium"
        cur_editor = normalize_editor(f_editor.result()) or "zed"
        cur_fm_desktop = f_fm.result().lower()
        cur_dock = f_dock.result() or "first-app"
    if "strata" in cur_fm_desktop:
        cur_fm = "strata"
    elif "nautilus" in cur_fm_desktop:
        cur_fm = "nautilus"
    elif "flea" in cur_fm_desktop:
        cur_fm = "flea"
    else:
        cur_fm = "folio"

    term_opts = make_options([
        ("ghostty", "Ghostty", ["ghostty"], "terminal ghostty"),
        ("foot", "foot", ["foot"], "terminal foot"),
        ("alacritty", "Alacritty", ["alacritty"], "terminal alacritty"),
        ("kitty", "Kitty", ["kitty"], "terminal kitty"),
    ], cur_term)

    browser_opts = make_options([
        ("chromium", "Chromium", ["chromium"], "browser chromium"),
        ("chrome", "Google Chrome", ["google-chrome"], "browser chrome"),
        ("brave", "Brave", ["brave-bin", "brave"], "browser brave"),
        ("brave-origin", "Brave Origin", ["brave-origin-bin"], "browser brave-origin"),
        ("firefox", "Firefox", ["firefox"], "browser firefox"),
        ("zen", "Zen Browser", ["zen-browser-bin"], "browser zen"),
        ("edge", "Microsoft Edge", ["microsoft-edge-stable-bin"], "browser edge"),
        ("ladybird", "Ladybird", ["ladybird-bin", "ladybird"], "browser ladybird"),
    ], cur_browser)

    editor_opts = make_options([
        ("zed", "Zed", ["zed"], "editor zed"),
        ("nvim", "Neovim", ["neovim"], ""),
        ("plain", "Plain", ["plain"], ""),
        ("code", "VS Code", ["visual-studio-code-bin", "code"], "editor vscode"),
        ("helix", "Helix", ["helix"], "editor helix"),
        ("emacs", "Emacs", ["emacs", "omarchy-emacs"], "editor emacs"),
    ], cur_editor)

    fm_opts = []
    for val, label, pkgs, desc in [
        ("strata", "Strata", ["strata", "strata-bin"], "fast, keyboard-first (default)"),
        ("nautilus", "Nautilus", ["nautilus"], "GNOME Files"),
        ("flea", "Flea", ["flea"], "built for Omarchy"),
        ("folio", "Folio", ["folio"], "Omarchy stock file manager"),
    ]:
        st = status_for(pkgs)
        tags = []
        if val.lower() == cur_fm.lower():
            tags.append("current")
        if st == "planned" or (st is None and val.lower() != cur_fm.lower()):
            tags.append("will install")
        tag_str = " · ".join(tags)
        hint = f"{tag_str} · {desc}" if tag_str else desc
        fm_opts.append({"value": val, "label": label, "hint": hint})

    dock_opts = []
    for val, label, desc in [
        ("first-app", "Hidden on app", "visible on empty workspace, hides when an app opens"),
        ("always", "Always visible", "keep the dock visible at all times"),
        ("hidden", "Always hidden", "auto-hide until pointer reaches its edge"),
        ("off", "Off", "turn the dock off"),
    ]:
        hint = f"current · {desc}" if val.lower() == cur_dock.lower() else desc
        dock_opts.append({"value": val, "label": label, "hint": hint})

    tabs = [
        {
            "key": "terminal",
            "name": "Terminal",
            "mode": "single",
            "current": cur_term,
            "default": saved_defaults.get("terminal", "ghostty"),
            "options": term_opts,
        },
        {
            "key": "browser",
            "name": "Browser",
            "mode": "single",
            "current": cur_browser,
            "default": saved_defaults.get("browser", "chromium"),
            "options": browser_opts,
        },
        {
            "key": "editor",
            "name": "Editor",
            "mode": "single",
            "current": cur_editor,
            "default": normalize_editor(saved_defaults.get("editor", "zed")) or "zed",
            "options": editor_opts,
        },
        {
            "key": "files",
            "name": "Files",
            "mode": "single",
            "current": cur_fm,
            "default": saved_defaults.get("files", "strata"),
            "needs_sync": not file_manager_synced(cur_fm),
            "options": fm_opts,
        },
        {
            "key": "dock",
            "name": "Dock",
            "mode": "single",
            "current": cur_dock,
            "default": saved_defaults.get("dock", "first-app"),
            "options": dock_opts,
        },
        {
            "key": "keybindings",
            "name": "Keybindings",
            "mode": "multi",
            "current": saved_kb,
            "options": KEYBINDING_PRESETS,
        },
    ]
    return [t for t in tabs if t["options"]]


def main() -> int:
    plan_path = sys.argv[1] if len(sys.argv) > 1 else ""
    saved_kb_csv = sys.argv[2] if len(sys.argv) > 2 else ""
    saved_kb = {x for x in saved_kb_csv.split(",") if x}

    installed = get_installed_pkgs()
    plan = load_json_file(plan_path) if plan_path else {}
    saved_defaults = load_saved_defaults()
    tabs = build_tabs(plan, installed, saved_kb, saved_defaults)
    if not tabs:
        sys.stdout.write(json.dumps({"defaults": {}, "keybindings": []}) + "\n")
        return 0

    cursors = []
    chosen_idx = {}
    multi_selected = {}
    for idx, tab in enumerate(tabs):
        if tab["mode"] == "multi":
            cursors.append(0)
            multi_selected[idx] = [opt["value"] in tab["current"] for opt in tab["options"]]
        else:
            desired = tab.get("default", "")
            c = None
            if desired:
                for i, opt in enumerate(tab["options"]):
                    if opt["value"].lower() == desired.lower():
                        c = i
                        break
            if c is None:
                c = 0
                for i, opt in enumerate(tab["options"]):
                    if opt["value"].lower() == tab["current"].lower():
                        c = i
                        break
            cursors.append(c)
            chosen_idx[idx] = c

    tab_idx = 0
    try:
        tty_in, tty_out = open_tty()
    except RuntimeError as exc:
        sys.stderr.write(f"error: {exc}\n")
        return 2
    fd = tty_in.fileno()
    old_attrs = termios.tcgetattr(fd)

    max_visible = max(len(t["options"]) for t in tabs)
    max_visible = max(6, min(10, max_visible))
    scrolls = [0] * len(tabs)
    total_lines = max_visible + 3

    def render(first: bool = False) -> None:
        tab = tabs[tab_idx]
        opts = tab["options"]
        cur = cursors[tab_idx]
        if cur < scrolls[tab_idx]:
            scrolls[tab_idx] = cur
        elif cur >= scrolls[tab_idx] + max_visible:
            scrolls[tab_idx] = cur - max_visible + 1
        sc = scrolls[tab_idx]

        try:
            max_w = max(20, os.get_terminal_size(fd).columns - 1)
        except OSError:
            max_w = 79

        if not first:
            tty_out.write(f"\033[{total_lines}A")
        tty_out.write("\033[?7l")

        # Tab strip
        tab_strs = []
        for idx, t in enumerate(tabs):
            if t["mode"] == "multi":
                picked = {o["value"] for o, s in zip(t["options"], multi_selected[idx]) if s}
                changed = len(picked) > 0
            else:
                chosen_val = t["options"][chosen_idx[idx]]["value"]
                changed = chosen_val.lower() != t["current"].lower() or bool(t.get("needs_sync"))
            star = "*" if changed else ""
            if idx == tab_idx:
                tab_strs.append(f"{BG_TAB}{BOLD} {t['name']}{star} {RESET}")
            else:
                col = WARN if changed else SUB
                tab_strs.append(f"{col} {t['name']}{star} {RESET}")
        tab_line = clip_ansi(f"{RAIL}│{RESET}  " + " ".join(tab_strs), max_w)
        tty_out.write(f"\r\033[2K{tab_line}\n")
        tty_out.write(f"\r\033[2K{RAIL}│{RESET}\n")

        is_multi = (tab["mode"] == "multi")
        for row in range(max_visible):
            i = sc + row
            if i < len(opts):
                opt = opts[i]
                is_cur = (i == cur)
                pointer = f"{ACCENT}› {RESET}" if is_cur else "  "
                if is_multi:
                    is_sel = multi_selected[tab_idx][i]
                    box = f"{ACCENT}◼{RESET}" if is_sel else f"{SUB}◻{RESET}"
                    lbl_col = f"{BOLD}{TEXT}" if is_cur else (ACCENT if is_sel else SUB)
                    hint_str = f"  {TEXT}{opt['hint']}{RESET}" if (is_cur and opt["hint"]) else ""
                else:
                    is_sel = (i == chosen_idx[tab_idx])
                    box = f"{ACCENT}◼{RESET}" if is_sel else f"{SUB}◻{RESET}"
                    lbl_col = f"{BOLD}{TEXT}" if is_cur else (ACCENT if is_sel else SUB)
                    hint_str = ""
                    if opt["hint"]:
                        hcol = ACCENT if "will install" in opt["hint"] else (TEXT if is_cur else RAIL)
                        hint_str = f"  {hcol}{opt['hint']}{RESET}"
                row_line = clip_ansi(
                    f"{RAIL}│{RESET}  {pointer}{box} {lbl_col}{opt['label']}{RESET}{hint_str}",
                    max_w,
                )
                tty_out.write(f"\r\033[2K{row_line}\n")
            else:
                tty_out.write(f"\r\033[2K{RAIL}│{RESET}\n")

        enter_hint = "enter continue" if tab_idx == len(tabs) - 1 else "enter next tab"
        action_hint = "space toggle" if is_multi else "space select"
        footer = f"{action_hint} · ↑↓ navigate · ←→/tab section · {enter_hint} · esc skip"
        footer_line = clip_ansi(f"{RAIL}│{RESET}  {RAIL}{footer}{RESET}", max_w)
        tty_out.write(f"\r\033[2K{footer_line}\n")
        tty_out.write("\033[J\033[?7h")
        tty_out.flush()

    cancelled = False
    interrupted = False
    try:
        tty_out.write(f"{ACCENT}◇  {RESET}{BOLD}{TEXT}Choose default apps & keybindings{RESET}\n")
        tty_out.write("\033[?25l")
        tty_out.flush()
        tty.setraw(fd)
        render(first=True)

        while True:
            tab = tabs[tab_idx]
            opts = tab["options"]
            key = read_key(fd)
            if key in ("UP", "k"):
                cursors[tab_idx] = (cursors[tab_idx] - 1) % len(opts)
            elif key in ("DOWN", "j"):
                cursors[tab_idx] = (cursors[tab_idx] + 1) % len(opts)
            elif key in ("TAB", "RIGHT", "l"):
                tab_idx = (tab_idx + 1) % len(tabs)
            elif key in ("SHIFT_TAB", "LEFT", "h"):
                tab_idx = (tab_idx - 1) % len(tabs)
            elif key in ("SPACE", "x"):
                if tab["mode"] == "multi":
                    multi_selected[tab_idx][cursors[tab_idx]] = not multi_selected[tab_idx][cursors[tab_idx]]
                else:
                    chosen_idx[tab_idx] = cursors[tab_idx]
            elif key == "ENTER":
                if tab_idx < len(tabs) - 1:
                    tab_idx += 1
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
        tty_out.write(f"\033[{total_lines}A")
        for _ in range(total_lines):
            tty_out.write("\r\033[2K\n")
        tty_out.write(f"\033[{total_lines}A")

        defaults_changes = {}
        kb_chosen = []
        if not cancelled:
            for idx, tab in enumerate(tabs):
                if tab["mode"] == "multi":
                    kb_chosen = [
                        opt["value"]
                        for opt, sel in zip(tab["options"], multi_selected[idx])
                        if sel
                    ]
                else:
                    val = tab["options"][chosen_idx[idx]]["value"]
                    if val.lower() != tab["current"].lower() or tab.get("needs_sync"):
                        defaults_changes[tab["key"]] = val

        if interrupted:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}cancelled{RESET}\n")
        elif cancelled:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}kept current defaults{RESET}\n")
        elif defaults_changes or kb_chosen:
            for k, v in defaults_changes.items():
                tty_out.write(f"{RAIL}│{RESET}  {ACCENT}✓{RESET} {SUB}{k} -> {v}{RESET}\n")
            for kb in kb_chosen:
                tty_out.write(f"{RAIL}│{RESET}  {ACCENT}◼{RESET} {SUB}keybinding: {kb}{RESET}\n")
        else:
            tty_out.write(f"{RAIL}│{RESET}  {SUB}kept current defaults{RESET}\n")
        tty_out.write(f"{RAIL}│{RESET}\n")
        tty_out.write("\033[?7h\033[?25h")
        tty_out.flush()
        tty_in.close()
        tty_out.close()

    if interrupted:
        return 130
    if not cancelled:
        sys.stdout.write(json.dumps({"defaults": defaults_changes, "keybindings": kb_chosen}) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
