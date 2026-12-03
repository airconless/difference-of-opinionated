#!/usr/bin/env python3
"""Update rice.toml with the user's chosen configuration after a Guided/Manual run,
so future YOLO mode runs re-apply their exact setup (e.g., after an Omarchy update).
"""

import json
import re
import sys
from pathlib import Path


def format_toml_list(items: list[str]) -> str:
    if not items:
        return "[]"
    lines = ["["]
    for item in items:
        escaped = item.replace("\\", "\\\\").replace('"', '\\"')
        lines.append(f'  "{escaped}",')
    lines.append("]")
    return "\n".join(lines)


def replace_toml_array(text: str, key: str, items: list[str]) -> str:
    pattern = re.compile(rf'(?m)^({re.escape(key)}\s*=\s*)\[[\s\S]*?\]')
    replacement = rf'\g<1>{format_toml_list(items)}'
    return pattern.sub(replacement, text, count=1)


def main() -> int:
    if len(sys.argv) != 3:
        return 1
    rice_path = Path(sys.argv[1])
    plan_path = Path(sys.argv[2])

    plan = json.loads(plan_path.read_text(encoding="utf-8"))
    text = rice_path.read_text(encoding="utf-8")

    # 1. Mark that user has customized their YOLO profile
    if re.search(r'(?m)^customized\s*=', text):
        text = re.sub(r'(?m)^customized\s*=.*', 'customized = true', text, count=1)
    else:
        text = re.sub(r'(?m)^(\[meta\]\n)', r'\1customized = true\n', text, count=1)

    # 2. Update [clean] preselections if Clean module ran
    clean = plan.get("clean", {})
    if plan.get("meta", {}).get("clean_ran"):
        # Merge newly chosen removals into preselect lists (deduplicated, preserving order)
        for plan_key, toml_key in [
            ("pkgs", "preselect_packages"),
            ("webapps", "preselect_webapps"),
            ("launchers", "preselect_launchers"),
            ("tuis", "preselect_tuis"),
        ]:
            vals = clean.get(plan_key, [])
            if vals:
                # Read existing list from toml so previously removed items stay remembered
                m = re.search(rf'(?m)^{re.escape(toml_key)}\s*=\s*\[([\s\S]*?)\]', text)
                existing = re.findall(r'"([^"]+)"', m.group(1)) if m else []
                merged = list(dict.fromkeys(existing + vals))
                text = replace_toml_array(text, toml_key, merged)

    # 3. Update [[apps.catalog]] default = true for any apps the user chose to install
    installed_targets = set(
        plan.get("apps", {}).get("install", [])
        + plan.get("apps", {}).get("aur", [])
        + plan.get("apps", {}).get("curated", [])
        + [s.get("cmd", "") for s in plan.get("apps", {}).get("scripts", [])]
        + [p.get("url", "") for p in plan.get("apps", {}).get("plugins", [])]
    )
    if installed_targets:
        blocks = re.split(r'(?m)(?=^\[\[apps\.catalog\]\])', text)
        new_blocks = []
        for blk in blocks:
            if blk.startswith("[[apps.catalog]]"):
                m = re.search(r'(?m)^target\s*=\s*"([^"]+)"', blk)
                if m and m.group(1) in installed_targets:
                    blk = re.sub(r'(?m)^default\s*=\s*false', 'default = true', blk)
            new_blocks.append(blk)
        text = "".join(new_blocks)

    # 4. Update [defaults] in rice.toml for any defaults changed in this run
    defaults = plan.get("defaults", {})
    if defaults:
        lines = text.splitlines(keepends=True)
        in_defaults = False
        out_lines = []
        for line in lines:
            stripped = line.strip()
            if stripped.startswith("[") and stripped.endswith("]"):
                in_defaults = (stripped == "[defaults]")
            elif in_defaults:
                m = re.match(r'^(\s*)([a-z_]+)(\s*=\s*)"[^"]*"(.*)', line)
                if m and m.group(2) in defaults and defaults[m.group(2)]:
                    val = str(defaults[m.group(2)]).replace('"', '\\"')
                    line = f'{m.group(1)}{m.group(2)}{m.group(3)}"{val}"{m.group(4)}\n'
            out_lines.append(line)
        text = "".join(out_lines)

    rice_path.write_text(text, encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
