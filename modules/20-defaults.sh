#!/usr/bin/env bash
# Module 20: Tabbed interactive Defaults & Keybindings (Terminal, Browser, Editor, Files, Dock, Keybindings).

set -euo pipefail
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"

MODE="${1:-both}"

do_plan() {
  log_header "Defaults & keybindings"

  mapfile -t saved_kb < <(cfg_list '.keybindings.presets')
  local saved_kb_csv=""
  if (( ${#saved_kb[@]} > 0 )); then
    saved_kb_csv="$(IFS=,; echo "${saved_kb[*]}")"
  fi

  # Interactive tabbed picker in Guided / Dry-run TTY mode
  if [[ "${AUTO_PLAN:-false}" != "true" && -t 0 ]]; then
    local result_json="" picker_rc=0
    result_json="$(python3 "$REPO_DIR/lib/defaults-picker.py" "$PLAN_FILE" "$saved_kb_csv")" || picker_rc=$?
    (( picker_rc == 130 )) && exit 130
    if [[ -n "$result_json" ]]; then
      local def_json kb_json def_n kb_n
      def_json="$(jq -c '.defaults // {}' <<< "$result_json")"
      kb_json="$(jq -c '.keybindings // []' <<< "$result_json")"
      def_n="$(jq -r 'length' <<< "$def_json")"
      kb_n="$(jq -r 'length' <<< "$kb_json")"
      if (( def_n > 0 )); then
        plan_jq --argjson d "$def_json" '.defaults = $d'
      fi
      if (( kb_n > 0 )); then
        plan_jq --argjson k "$kb_json" '.keybindings = $k'
      fi
      if (( def_n + kb_n > 0 )); then
        log_info "Queued $def_n default(s), $kb_n keybinding preset(s)"
      fi
    fi
    return 0
  fi

  # YOLO / non-TTY mode: apply [defaults] & [keybindings] from rice.toml
  queue_if_diff() {
    local key=$1 actual=$2 desired=$3
    [[ -n "$desired" ]] || return 0
    if [[ "${actual,,}" == "${desired,,}" ]]; then
      log_ok "$key already '$actual'"
    else
      plan_jq --arg k "$key" --arg v "$desired" '.defaults[$k] = $v'
      log_info "Queued $key: $actual -> $desired"
    fi
  }

  local cur_fm_desktop cur_fm
  cur_fm_desktop="$(xdg-mime query default inode/directory 2>/dev/null || true)"
  case "${cur_fm_desktop,,}" in
    *strata*)   cur_fm="strata" ;;
    *nautilus*) cur_fm="nautilus" ;;
    *flea*)     cur_fm="flea" ;;
    *)          cur_fm="folio" ;;
  esac

  local cur_editor
  cur_editor="$(omarchy default editor 2>/dev/null || true)"
  [[ "${cur_editor,,}" == "zeditor" ]] && cur_editor="zed"

  queue_if_diff browser  "$(omarchy default browser 2>/dev/null || true)"  "$(cfg_get '.defaults.browser')"
  queue_if_diff terminal "$(omarchy default terminal 2>/dev/null || true)" "$(cfg_get '.defaults.terminal')"
  queue_if_diff editor   "$cur_editor"                                     "$(cfg_get '.defaults.editor')"

  local desired_fm
  desired_fm="$(cfg_get '.defaults.files')"
  if [[ -n "$desired_fm" ]]; then
    local fm_shim="$HOME/.local/bin/folio"
    local strata_portal="$HOME/.local/share/xdg-desktop-portal/portals/strata.portal"
    local portal_cfg="${XDG_CONFIG_HOME:-$HOME/.config}/xdg-desktop-portal/hyprland-portals.conf"
    local cur_portal=""
    [[ -f "$portal_cfg" ]] && cur_portal="$(grep -m1 '^org\.freedesktop\.impl\.portal\.FileChooser=' "$portal_cfg" 2>/dev/null | cut -d= -f2- || true)"
    local fm_synced="true"
    if [[ "${cur_fm,,}" != "${desired_fm,,}" ]]; then
      fm_synced="false"
    else
      case "${desired_fm,,}" in
        strata)
          if [[ ! -x "$fm_shim" ]] || ! grep -q "exec strata " "$fm_shim" 2>/dev/null ||
             [[ ! -f "$strata_portal" ]] || [[ "$cur_portal" != strata* ]]; then
            fm_synced="false"
          fi
          ;;
        flea)
          if [[ ! -x "$fm_shim" ]] || ! grep -q "exec flea " "$fm_shim" 2>/dev/null ||
             [[ -f "$strata_portal" ]] || [[ "$cur_portal" != flea* ]]; then
            fm_synced="false"
          fi
          ;;
        nautilus)
          if [[ ! -x "$fm_shim" ]] || ! grep -q "exec nautilus " "$fm_shim" 2>/dev/null ||
             [[ -f "$strata_portal" ]] || [[ "$cur_portal" != "gtk" ]]; then
            fm_synced="false"
          fi
          ;;
        folio)
          if [[ -f "$fm_shim" ]] || [[ -f "$strata_portal" ]] || [[ "$cur_portal" != folio* ]]; then
            fm_synced="false"
          fi
          ;;
      esac
    fi
    if [[ "$fm_synced" == "true" ]]; then
      log_ok "files already '$cur_fm'"
    else
      plan_jq --arg v "$desired_fm" '.defaults.files = $v'
      if [[ "${cur_fm,,}" == "${desired_fm,,}" ]]; then
        log_info "Queued files: $desired_fm (update folio shim / portal / D-Bus service)"
      else
        log_info "Queued files: $cur_fm -> $desired_fm"
      fi
    fi
  fi

  queue_if_diff dock     "$(omarchy dock visibility 2>/dev/null || true)"  "$(cfg_get '.defaults.dock')"
  queue_if_diff theme    "$(omarchy theme current 2>/dev/null || true)"    "$(cfg_get '.defaults.theme')"
  queue_if_diff font     "$(omarchy font current 2>/dev/null || true)"     "$(cfg_get '.defaults.font')"

  if (( ${#saved_kb[@]} > 0 )); then
    local kb_j
    kb_j="$(printf '%s\n' "${saved_kb[@]}" | jq -R 'select(length > 0)' | jq -s .)"
    plan_jq --argjson kb "$kb_j" '.keybindings += $kb'
    log_info "Queued ${#saved_kb[@]} keybinding preset(s)"
  fi
}

_backup_filemanager1_service() {
  local svc="$HOME/.local/share/dbus-1/services/org.freedesktop.FileManager1.service"
  [[ -f "$svc" ]] || return 0
  local bak="${svc}.bak"
  [[ -f "$bak" ]] && bak="${svc}.bak.$(date +%s)"
  run_cmd mv "$svc" "$bak"
}

_write_filemanager1_service() {
  local exec_cmd=$1
  local dir="$HOME/.local/share/dbus-1/services"
  local svc="$dir/org.freedesktop.FileManager1.service"
  local desired
  desired="$(printf '[D-BUS Service]\nName=org.freedesktop.FileManager1\nExec=%s' "$exec_cmd")"
  if [[ -f "$svc" && "$(cat "$svc")" == "$desired" ]]; then
    return 0
  fi
  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "dry-run: write $svc (Exec=$exec_cmd)"
    return 0
  fi
  _backup_filemanager1_service
  mkdir -p "$dir"
  printf '%s\n' "$desired" > "$svc"
}

_write_folio_shim() {
  local target_bin=$1
  local shim="$HOME/.local/bin/folio"
  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "dry-run: write $shim -> exec $target_bin \"\$@\""
    return 0
  fi
  mkdir -p "$HOME/.local/bin"
  printf '#!/bin/bash\nexec %s "$@"\n' "$target_bin" > "$shim"
  chmod +x "$shim"
}

_remove_folio_shim() {
  local shim="$HOME/.local/bin/folio"
  [[ -f "$shim" ]] || return 0
  run_cmd rm -f "$shim"
}

_set_filechooser_portal() {
  local want=$1
  local portal_dir="${XDG_CONFIG_HOME:-$HOME/.config}/xdg-desktop-portal"
  local portal_cfg="$portal_dir/hyprland-portals.conf"
  local cur=""
  if [[ -f "$portal_cfg" ]]; then
    cur="$(grep -m1 '^org\.freedesktop\.impl\.portal\.FileChooser=' "$portal_cfg" 2>/dev/null | cut -d= -f2- || true)"
  fi
  if [[ "$cur" == "$want" ]]; then
    return 0
  fi
  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "dry-run: set org.freedesktop.impl.portal.FileChooser=$want in $portal_cfg"
    return 0
  fi
  mkdir -p "$portal_dir"
  if [[ ! -f "$portal_cfg" ]]; then
    printf '[preferred]\norg.freedesktop.impl.portal.FileChooser=%s\ndefault=hyprland;gtk\norg.freedesktop.impl.portal.Secret=gnome-keyring\n' "$want" > "$portal_cfg"
  elif grep -q '^org\.freedesktop\.impl\.portal\.FileChooser=' "$portal_cfg"; then
    sed --follow-symlinks -i "s|^org\.freedesktop\.impl\.portal\.FileChooser=.*|org.freedesktop.impl.portal.FileChooser=$want|" "$portal_cfg"
  elif grep -q '^\[preferred\]$' "$portal_cfg"; then
    sed --follow-symlinks -i "/^\[preferred\]$/a org.freedesktop.impl.portal.FileChooser=$want" "$portal_cfg"
  else
    printf '\n[preferred]\norg.freedesktop.impl.portal.FileChooser=%s\n' "$want" >> "$portal_cfg"
  fi
  if command -v systemctl >/dev/null 2>&1; then
    systemctl --user restart xdg-desktop-portal 2>/dev/null || true
  fi
}

_uninstall_strata_portal() {
  local strata_portal="$HOME/.local/share/xdg-desktop-portal/portals/strata.portal"
  if [[ -f "$strata_portal" ]] && command -v strata >/dev/null 2>&1; then
    run_cmd strata --uninstall-portal
  fi
}

_uninstall_flea_default() {
  if command -v flea >/dev/null 2>&1; then
    local portal_cfg="${XDG_CONFIG_HOME:-$HOME/.config}/xdg-desktop-portal/hyprland-portals.conf"
    if [[ -f "$HOME/.local/share/xdg-desktop-portal/portals/flea.portal" ]] ||
       grep -q '^org\.freedesktop\.impl\.portal\.FileChooser=.*flea' "$portal_cfg" 2>/dev/null; then
      run_cmd flea --default off
    fi
  fi
}

_apply_file_manager() {
  local fm=$1
  case "$fm" in
    strata)
      _uninstall_flea_default
      if ! command -v strata >/dev/null 2>&1; then
        log_info "Installing strata"
        run_cmd omarchy pkg add strata
      fi
      _write_filemanager1_service "/usr/bin/strata --gapplication-service"
      run_cmd xdg-mime default io.github.lgse.Strata.desktop inode/directory
      _write_folio_shim strata
      run_cmd strata --install-portal
      ;;
    nautilus)
      _uninstall_strata_portal
      _uninstall_flea_default
      if ! command -v nautilus >/dev/null 2>&1; then
        log_info "Installing nautilus"
        run_cmd omarchy pkg add nautilus
      fi
      _write_filemanager1_service "/usr/bin/nautilus --gapplication-service"
      run_cmd xdg-mime default org.gnome.Nautilus.desktop inode/directory
      _write_folio_shim nautilus
      _set_filechooser_portal "gtk"
      ;;
    flea)
      _uninstall_strata_portal
      if ! command -v flea >/dev/null 2>&1; then
        log_info "Installing flea"
        run_cmd omarchy pkg add flea
      fi
      local svc="$HOME/.local/share/dbus-1/services/org.freedesktop.FileManager1.service"
      if [[ -f "$svc" ]] && ! grep -q "flea" "$svc" 2>/dev/null; then
        _backup_filemanager1_service
      fi
      run_cmd flea --default
      _write_folio_shim flea
      ;;
    folio)
      _uninstall_strata_portal
      _uninstall_flea_default
      if ! pacman -Qi folio >/dev/null 2>&1; then
        log_info "Installing folio"
        run_cmd omarchy pkg add folio
      fi
      _backup_filemanager1_service
      run_cmd xdg-mime default folio.desktop inode/directory
      _remove_folio_shim
      _set_filechooser_portal "folio;gtk"
      ;;
  esac
}

do_apply() {
  local def_count kb_count
  def_count="$(jq -r '.defaults | length' "$PLAN_FILE")"
  kb_count="$(jq -r '.keybindings | length' "$PLAN_FILE")"
  (( def_count + kb_count > 0 )) || return 0

  log_header "Defaults & keybindings"

  local k v
  while IFS=$'\t' read -r k v; do
    case "$k" in
      browser|terminal|editor)
        log_info "Setting default $k -> $v"
        run_cmd omarchy default "$k" "$v"
        ;;
      files)
        log_info "Setting default file manager -> $v"
        _apply_file_manager "$v"
        ;;
      dock)
        log_info "Setting dock visibility -> $v"
        run_cmd omarchy dock visibility "$v"
        ;;
      theme)
        log_info "Setting theme -> $v"
        run_cmd omarchy theme set "$v"
        ;;
      font)
        log_info "Setting font -> $v"
        run_cmd omarchy font set "$v"
        ;;
    esac
  done < <(jq -r '.defaults | to_entries[] | "\(.key)\t\(.value)"' "$PLAN_FILE")

  if (( kb_count > 0 )); then
    local kb_json
    kb_json="$(jq -c '.keybindings' "$PLAN_FILE")"
    log_info "Writing $kb_count keybinding preset(s) into dotfiles/hypr/bindings.lua"
    run_cmd python3 "$REPO_DIR/lib/write-hypr-tweaks.py" "$REPO_DIR" "{}" "$kb_json"
    link_config "$REPO_DIR/dotfiles/hypr/bindings.lua" "$HOME/.config/hypr/bindings.lua"
    if [[ "$DRY_RUN" != "true" ]] && command -v hyprctl >/dev/null 2>&1; then
      hyprctl reload >/dev/null
      local errors
      errors="$(hyprctl configerrors 2>/dev/null || true)"
      if [[ -n "$errors" ]]; then
        log_err "Hyprland reported config errors:"
        echo "$errors" >&2
        exit 1
      fi
      log_ok "Keybindings applied & Hyprland validated"
    fi
  fi

  log_ok "Defaults & keybindings updated"
}

case "$MODE" in
  --plan)  do_plan ;;
  --apply) do_apply ;;
  both)    do_plan; do_apply ;;
  *) echo "Unknown mode: $MODE" >&2; exit 1 ;;
esac
