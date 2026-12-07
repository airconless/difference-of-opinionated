#!/usr/bin/env bash
# Read-only drift & health check (inspired by `vp check`).
# Exits 0 if everything matches rice.toml, 1 if drift is detected.

set -euo pipefail
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"

drift=0
json_items=()

_record() {
  local section=$1 status=$2 message=$3
  if [[ "${JSON_OUTPUT:-false}" == "true" ]]; then
    json_items+=("$(jq -nc --arg s "$section" --arg st "$status" --arg m "$message" '{section: $s, status: $st, message: $m}')")
    return 0
  fi
  case "$status" in
    ok)   log_ok "$message" ;;
    warn) log_warn "$message" ;;
    err)  log_err "$message" ;;
    *)    log_info "$message" ;;
  esac
}

_section() {
  [[ "${JSON_OUTPUT:-false}" == "true" ]] || log_header "$1"
}

_sep() {
  [[ "${JSON_OUTPUT:-false}" == "true" ]] || _rail
}

# 1. Defaults
_section "Defaults"
check_default() {
  local label=$1
  local actual=$2
  local desired=$3
  [[ -n "$desired" ]] || return 0
  if [[ "${actual,,}" == "${desired,,}" ]]; then
    _record "defaults" "ok" "$label: $actual"
  else
    _record "defaults" "warn" "$label: $actual (expected $desired)"
    drift=$((drift + 1))
  fi
}

cur_fm_desktop="$(xdg-mime query default inode/directory 2>/dev/null || true)"
case "${cur_fm_desktop,,}" in
  *strata*)   cur_fm="strata" ;;
  *nautilus*) cur_fm="nautilus" ;;
  *flea*)     cur_fm="flea" ;;
  *)          cur_fm="folio" ;;
esac

cur_editor="$(omarchy default editor 2>/dev/null || echo '?')"
[[ "${cur_editor,,}" == "zeditor" ]] && cur_editor="zed"

check_default "browser"  "$(omarchy default browser 2>/dev/null || echo '?')"  "$(cfg_get '.defaults.browser')"
check_default "terminal" "$(omarchy default terminal 2>/dev/null || echo '?')" "$(cfg_get '.defaults.terminal')"
check_default "editor"   "$cur_editor"                                         "$(cfg_get '.defaults.editor')"
check_default "files"    "$cur_fm"                                             "$(cfg_get '.defaults.files')"
desired_fm="$(cfg_get '.defaults.files')"
if [[ -n "$desired_fm" ]]; then
  portal_cfg="${XDG_CONFIG_HOME:-$HOME/.config}/xdg-desktop-portal/hyprland-portals.conf"
  cur_portal=""
  [[ -f "$portal_cfg" ]] && cur_portal="$(grep -m1 '^org\.freedesktop\.impl\.portal\.FileChooser=' "$portal_cfg" 2>/dev/null | cut -d= -f2- || true)"
  if [[ "${desired_fm,,}" != "folio" ]]; then
    if [[ -x "$HOME/.local/bin/folio" ]] && grep -q "exec ${desired_fm,,} " "$HOME/.local/bin/folio" 2>/dev/null; then
      _record "defaults" "ok" "folio shim: ~/.local/bin/folio -> $desired_fm"
    else
      _record "defaults" "warn" "folio shim: ~/.local/bin/folio missing (expected -> $desired_fm)"
      drift=$((drift + 1))
    fi
  fi
  case "${desired_fm,,}" in
    strata)
      if [[ -f "$HOME/.local/share/xdg-desktop-portal/portals/strata.portal" && "$cur_portal" == strata* ]]; then
        _record "defaults" "ok" "file chooser portal: strata"
      else
        _record "defaults" "warn" "file chooser portal: ${cur_portal:-unset} (expected strata)"
        drift=$((drift + 1))
      fi
      ;;
    flea)
      if [[ "$cur_portal" == flea* ]]; then
        _record "defaults" "ok" "file chooser portal: flea"
      else
        _record "defaults" "warn" "file chooser portal: ${cur_portal:-unset} (expected flea)"
        drift=$((drift + 1))
      fi
      ;;
    nautilus)
      if [[ "$cur_portal" == "gtk" ]]; then
        _record "defaults" "ok" "file chooser portal: gtk (Nautilus)"
      else
        _record "defaults" "warn" "file chooser portal: ${cur_portal:-unset} (expected gtk)"
        drift=$((drift + 1))
      fi
      ;;
    folio)
      if [[ "$cur_portal" == folio* ]]; then
        _record "defaults" "ok" "file chooser portal: folio"
      else
        _record "defaults" "warn" "file chooser portal: ${cur_portal:-unset} (expected folio;gtk)"
        drift=$((drift + 1))
      fi
      ;;
  esac
fi
check_default "dock"     "$(omarchy dock visibility 2>/dev/null || echo '?')"  "$(cfg_get '.defaults.dock')"
check_default "theme"    "$(omarchy theme current 2>/dev/null || echo '?')"    "$(cfg_get '.defaults.theme')"
check_default "font"     "$(omarchy font current 2>/dev/null || echo '?')"     "$(cfg_get '.defaults.font')"
_sep

# 2. Recommended Apps (default = true items)
_section "Recommended apps"
_ensure_cfg_json
_ensure_installed_pkgs
declare -A _inst=()
while IFS= read -r _p; do [[ -n "$_p" ]] && _inst[$_p]=1; done < "$INSTALLED_PKGS_FILE"

checked_count=0
missing=()
while IFS=$'\t' read -r name check; do
  [[ -n "$name" ]] || continue
  checked_count=$((checked_count + 1))
  ok="false"
  case "$check" in
    pkg:*)     [[ -n "${_inst[${check#pkg:}]:-}" ]] && ok="true" ;;
    cmd:*)     command -v "${check#cmd:}" >/dev/null 2>&1 && ok="true" ;;
    desktop:*) f="${check#desktop:}"; [[ -f "$HOME/.local/share/applications/$f" || -f "/usr/share/applications/$f" ]] && ok="true" ;;
    plugin:*)  [[ -d "$HOME/.config/omarchy/plugins/${check#plugin:}" ]] && ok="true" ;;
  esac
  [[ "$ok" == "false" ]] && missing+=("$name")
done < <(jq -r '(.apps.catalog // [])[] | select(.default == true) | [.name, (.check // ("pkg:" + .target))] | @tsv' <<< "$CONFIG_JSON")

if (( checked_count == 0 )); then
  _record "apps" "info" "No default apps configured in [[apps.catalog]]"
elif (( ${#missing[@]} == 0 )); then
  _record "apps" "ok" "All $checked_count default app(s) installed"
else
  _record "apps" "warn" "Missing ${#missing[@]} default app(s): ${missing[*]}"
  drift=$((drift + ${#missing[@]}))
fi
_sep

# 3. Dotfiles & Hyprland
_section "Dotfiles & Hyprland"
mapfile -t links < <(cfg_list '.dotfiles.links')
for rel in "${links[@]}"; do
  src="$REPO_DIR/dotfiles/$rel"
  dest="$HOME/.config/$rel"
  if [[ -L "$dest" && "$(readlink -f "$dest")" == "$(readlink -f "$src")" ]]; then
    _record "dotfiles" "ok" "~/.config/$rel linked"
  else
    _record "dotfiles" "warn" "~/.config/$rel not linked to repo"
    drift=$((drift + 1))
  fi
done

if command -v hyprctl >/dev/null 2>&1; then
  errors="$(hyprctl configerrors 2>/dev/null || true)"
  if [[ -z "$errors" ]]; then
    _record "dotfiles" "ok" "Hyprland config clean (0 errors)"
  else
    _record "dotfiles" "err" "Hyprland config errors detected"
    drift=$((drift + 1))
  fi
fi
_sep

# 4. Branding
_section "Branding"
brand_name="$(cfg_get '.meta.name')"
bootloader_title="$(cfg_get '.meta.bootloader_title')"

if [[ "$(cfg_bool '.branding.about')" == "true" ]]; then
  if [[ -L "$HOME/.config/omarchy/branding/about.txt" ]]; then
    _record "branding" "ok" "about.txt linked"
  else
    _record "branding" "warn" "about.txt not linked to repo"
    drift=$((drift + 1))
  fi
fi

if [[ "$(cfg_bool '.branding.screensaver')" == "true" ]]; then
  if [[ -L "$HOME/.config/omarchy/branding/screensaver.txt" ]]; then
    _record "branding" "ok" "screensaver.txt linked"
  else
    _record "branding" "warn" "screensaver.txt not linked to repo"
    drift=$((drift + 1))
  fi
fi

if [[ "$(cfg_bool '.branding.limine')" == "true" && -f /boot/limine.conf ]]; then
  if grep -q "^interface_branding: $bootloader_title$" /boot/limine.conf 2>/dev/null; then
    _record "branding" "ok" "Limine: $bootloader_title"
  else
    _record "branding" "warn" "Limine branding not yet set to '$bootloader_title'"
    drift=$((drift + 1))
  fi
fi

if [[ "$(cfg_bool '.branding.plymouth')" == "true" && -f /etc/plymouth/plymouthd.conf ]]; then
  if grep -q "^Theme=$brand_name$" /etc/plymouth/plymouthd.conf 2>/dev/null; then
    _record "branding" "ok" "Plymouth theme: $brand_name"
  else
    _record "branding" "warn" "Plymouth theme not yet set to '$brand_name'"
    drift=$((drift + 1))
  fi
fi

if [[ "$(cfg_bool '.branding.greetd')" == "true" && -f /etc/greetd/config.toml ]]; then
  if grep -q "/usr/local/share/${brand_name}-splash/greeter" /etc/greetd/config.toml 2>/dev/null &&
     [[ -f "/etc/pacman.d/hooks/85-${brand_name}-branding.hook" ]] &&
     cmp -s "/usr/local/share/${brand_name}-splash/ui/Logo.qml" /usr/share/omarchy/default/splash/ui/Logo.qml 2>/dev/null; then
    _record "branding" "ok" "greetd & startup cover: ${brand_name}-splash (+ pacman hook)"
  else
    _record "branding" "warn" "greetd / startup cover splash out of sync"
    drift=$((drift + 1))
  fi
fi
_sep

if [[ "${JSON_OUTPUT:-false}" == "true" ]]; then
  printf '%s\n' "${json_items[@]}" | jq -s --arg config "$(basename "$CONFIG_FILE")" --argjson drift "$drift" \
    '{config: $config, ok: ($drift == 0), drift: $drift, checks: .}'
  (( drift == 0 )) && exit 0 || exit 1
fi

if (( drift == 0 )); then
  ui_outro "Everything matches $(basename "$CONFIG_FILE")"
  exit 0
else
  log_warn "$drift item(s) out of sync — run ./setup.sh to apply"
  _rail
  ui_outro "Check complete ($drift drift)"
  exit 1
fi
