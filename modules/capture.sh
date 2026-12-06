#!/usr/bin/env bash
# Capture current machine's live Omarchy defaults back into rice.toml.

set -euo pipefail
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"

log_header "Capture Live Settings -> $(basename "$CONFIG_FILE")"

browser="$(omarchy default browser 2>/dev/null || true)"
terminal="$(omarchy default terminal 2>/dev/null || true)"
editor="$(omarchy default editor 2>/dev/null || true)"
[[ "${editor,,}" == "zeditor" ]] && editor="zed"
cur_fm_desktop="$(xdg-mime query default inode/directory 2>/dev/null || true)"
case "${cur_fm_desktop,,}" in
  *strata*)   files="strata" ;;
  *nautilus*) files="nautilus" ;;
  *flea*)     files="flea" ;;
  *)          files="folio" ;;
esac
dock="$(omarchy dock visibility 2>/dev/null || true)"
theme="$(omarchy theme current 2>/dev/null || true)"
font="$(omarchy font current 2>/dev/null || true)"

log_info "browser  = $browser"
log_info "terminal = $terminal"
log_info "editor   = $editor"
log_info "files    = $files"
log_info "dock     = $dock"
log_info "theme    = $theme"
log_info "font     = $font"

if [[ "$DRY_RUN" == "true" ]]; then
  log_info "dry-run: would update [defaults] in $CONFIG_FILE"
  exit 0
fi

python3 - "$CONFIG_FILE" "$browser" "$terminal" "$editor" "$files" "$dock" "$theme" "$font" <<'PY'
import re, sys
from pathlib import Path

path = Path(sys.argv[1])
updates = {
    "browser": sys.argv[2],
    "terminal": sys.argv[3],
    "editor": sys.argv[4],
    "files": sys.argv[5],
    "dock": sys.argv[6],
    "theme": sys.argv[7],
    "font": sys.argv[8],
}

text = path.read_text(encoding="utf-8")
lines = text.splitlines(keepends=True)
in_defaults = False
out = []
for line in lines:
    stripped = line.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        in_defaults = (stripped == "[defaults]")
    elif in_defaults:
        m = re.match(r'^(\s*)([a-z_]+)(\s*=\s*)"[^"]*"(.*)', line)
        if m and m.group(2) in updates and updates[m.group(2)]:
            val = updates[m.group(2)].replace('"', '\\"')
            line = f'{m.group(1)}{m.group(2)}{m.group(3)}"{val}"{m.group(4)}\n'
    out.append(line)

path.write_text("".join(out), encoding="utf-8")
PY

log_ok "Updated [defaults] in $(basename "$CONFIG_FILE")"
