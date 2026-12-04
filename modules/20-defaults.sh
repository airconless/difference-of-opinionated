#!/usr/bin/env bash
# Module 20: Tabbed interactive Defaults & Keybindings (Terminal, Browser, Editor, Files, Keybindings).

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
    local result_json
    result_json="$(python3 "$REPO_DIR/lib/defaults-picker.py" "$PLAN_FILE" "$saved_kb_csv" || true)"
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
    *strata*) cur_fm="strata" ;;
    *flea*)   cur_fm="flea" ;;
    *)        cur_fm="folio" ;;
  esac

  queue_if_diff browser  "$(omarchy default browser 2>/dev/null || true)"  "$(cfg_get '.defaults.browser')"
  queue_if_diff terminal "$(omarchy default terminal 2>/dev/null || true)" "$(cfg_get '.defaults.terminal')"
  queue_if_diff editor   "$(omarchy default editor 2>/dev/null || true)"   "$(cfg_get '.defaults.editor')"
  queue_if_diff files    "$cur_fm"                                         "$(cfg_get '.defaults.files')"
  queue_if_diff theme    "$(omarchy theme current 2>/dev/null || true)"    "$(cfg_get '.defaults.theme')"
  queue_if_diff font     "$(omarchy font current 2>/dev/null || true)"     "$(cfg_get '.defaults.font')"

  if (( ${#saved_kb[@]} > 0 )); then
    local kb_j
    kb_j="$(printf '%s\n' "${saved_kb[@]}" | jq -R 'select(length > 0)' | jq -s .)"
    plan_jq --argjson kb "$kb_j" '.keybindings += $kb'
    log_info "Queued ${#saved_kb[@]} keybinding preset(s)"
  fi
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
        case "$v" in
          flea)   run_cmd flea --default ;;
          strata) run_cmd xdg-mime default io.github.lgse.Strata.desktop inode/directory ;;
          folio)  run_cmd xdg-mime default folio.desktop inode/directory ;;
        esac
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
