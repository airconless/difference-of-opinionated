#!/usr/bin/env bash
# Module 30: Omaland-style interactive Hyprland & Input live tweaker + dotfile symlinks.

set -euo pipefail
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"

MODE="${1:-both}"

do_plan() {
  log_header "Dotfiles & Hyprland"

  # 1. Interactive Omaland-style live tweaker (unless YOLO/non-TTY)
  if [[ "${AUTO_PLAN:-false}" != "true" && -t 0 ]]; then
    local tweaks_json="" picker_rc=0
    tweaks_json="$(python3 "$REPO_DIR/lib/tweaker.py")" || picker_rc=$?
    (( picker_rc == 130 )) && exit 130
    if [[ -n "$tweaks_json" && "$tweaks_json" != "{}" ]]; then
      plan_jq --argjson t "$tweaks_json" '.dotfiles_tweaks = $t'
      local n
      n="$(jq -r 'length' <<< "$tweaks_json")"
      log_info "Queued $n Hyprland/Input tweak(s)"
    fi
  fi

  # 2. Symlinks from dotfiles/ -> ~/.config/
  mapfile -t links < <(cfg_list '.dotfiles.links')
  local rel src dest
  for rel in "${links[@]}"; do
    src="$REPO_DIR/dotfiles/$rel"
    dest="$HOME/.config/$rel"
    [[ -e "$src" ]] || continue
    if [[ -L "$dest" && "$(readlink -f "$dest")" == "$(readlink -f "$src")" ]]; then
      log_ok "~/.config/$rel already linked"
    else
      plan_jq --arg v "$rel" '.dotfiles += [$v]'
      log_info "Queued symlink: ~/.config/$rel"
    fi
  done
}

do_apply() {
  mapfile -t links < <(jq -r '.dotfiles[]' "$PLAN_FILE")
  local tweaks_json tweak_count
  tweaks_json="$(jq -c '.dotfiles_tweaks' "$PLAN_FILE")"
  tweak_count="$(jq -r '.dotfiles_tweaks | length' "$PLAN_FILE")"

  if (( ${#links[@]} == 0 && tweak_count == 0 )); then
    return 0
  fi

  log_header "Dotfiles & Hyprland"

  if (( tweak_count > 0 )); then
    log_info "Writing $tweak_count tweak(s) into fenced Lua blocks"
    run_cmd python3 "$REPO_DIR/lib/write-hypr-tweaks.py" "$REPO_DIR" "$tweaks_json"
    # On a fresh clone, dotfiles/hypr/*.lua may have just been created above; ensure they get linked
    local cfg_rel
    while IFS= read -r cfg_rel; do
      [[ -n "$cfg_rel" && -e "$REPO_DIR/dotfiles/$cfg_rel" ]] || continue
      if [[ ! -L "$HOME/.config/$cfg_rel" || "$(readlink -f "$HOME/.config/$cfg_rel")" != "$(readlink -f "$REPO_DIR/dotfiles/$cfg_rel")" ]]; then
        links+=("$cfg_rel")
      fi
    done < <(cfg_list '.dotfiles.links')
  fi

  local hypr_touched="false" rel
  local -A seen_links=()
  (( tweak_count > 0 )) && hypr_touched="true"
  for rel in "${links[@]}"; do
    [[ -n "$rel" && -z "${seen_links[$rel]:-}" ]] || continue
    seen_links["$rel"]=1
    [[ -e "$REPO_DIR/dotfiles/$rel" ]] || continue
    link_config "$REPO_DIR/dotfiles/$rel" "$HOME/.config/$rel"
    if [[ "$rel" == hypr/* ]]; then
      hypr_touched="true"
    fi
  done

  if [[ "$hypr_touched" == "true" && "$DRY_RUN" != "true" ]] && command -v hyprctl >/dev/null 2>&1; then
    log_info "Reloading and validating Hyprland config"
    hyprctl reload >/dev/null
    local errors
    errors="$(hyprctl configerrors 2>/dev/null || true)"
    if [[ -n "$errors" ]]; then
      log_err "Hyprland reported config errors:"
      echo "$errors" >&2
      exit 1
    fi
    log_ok "Hyprland reloaded with no config errors"
  fi
}

case "$MODE" in
  --plan)  do_plan ;;
  --apply) do_apply ;;
  both)    do_plan; do_apply ;;
  *) echo "Unknown mode: $MODE" >&2; exit 1 ;;
esac
