#!/usr/bin/env bash
# Cross-module safeguard checks + human-readable execution plan summary.

set -euo pipefail
# shellcheck source=common.sh
source "$REPO_DIR/lib/common.sh"

: "${PLAN_FILE:?PLAN_FILE must be set}"

run_safeguards() {
  log_header "Safeguard check"
  local issues=0

  # 1. Terminal safeguard: never leave the user with zero graphical terminals
  if jq -e '.clean.pkgs | index("foot") != null' "$PLAN_FILE" >/dev/null; then
    local has_alt_term="false"
    local alt_terms=(ghostty alacritty kitty wezterm konsole)
    local t
    for t in "${alt_terms[@]}"; do
      # Skip any terminal that is also queued for removal
      if jq -e --arg t "$t" '.clean.pkgs | index($t) != null' "$PLAN_FILE" >/dev/null; then
        continue
      fi
      if pacman -Qi "$t" >/dev/null 2>&1; then
        has_alt_term="true"
        break
      fi
      if jq -e --arg t "$t" '
        (.apps.install | index($t) != null) or
        (.apps.aur | index($t) != null) or
        (.defaults.terminal == $t) or
        (.apps.curated | any(. == ("terminal " + $t)))
      ' "$PLAN_FILE" >/dev/null; then
        has_alt_term="true"
        break
      fi
    done

    if [[ "$has_alt_term" == "false" ]]; then
      log_warn "Keeping 'foot' — no other terminal is installed or planned (prevents losing Super+Return)"
      plan_jq '.clean.pkgs |= map(select(. != "foot"))'
      issues=$((issues + 1))
    else
      log_ok "Safe to remove 'foot' (another terminal is installed or planned)"
    fi
  fi

  # 2. Browser safeguard: warn if removing google-chrome with no other browser
  if jq -e '.clean.pkgs | index("google-chrome") != null' "$PLAN_FILE" >/dev/null; then
    local has_alt_browser="false"
    local alt_browsers=(chromium firefox brave-bin brave-origin-bin zen-browser-bin microsoft-edge-stable-bin)
    local b
    for b in "${alt_browsers[@]}"; do
      if pacman -Qi "$b" >/dev/null 2>&1; then
        has_alt_browser="true"
        break
      fi
    done
    if jq -e '
      (.defaults.browser != null and .defaults.browser != "chrome") or
      (.apps.install | any(. == "chromium" or . == "firefox")) or
      (.apps.curated | any(startswith("browser ")))
    ' "$PLAN_FILE" >/dev/null; then
      has_alt_browser="true"
    fi

    if [[ "$has_alt_browser" == "false" ]]; then
      log_warn "Keeping 'google-chrome' — no other browser is installed or planned"
      plan_jq '.clean.pkgs |= map(select(. != "google-chrome"))'
      issues=$((issues + 1))
    else
      log_ok "Safe to remove 'google-chrome' (another browser is installed or planned)"
    fi
  fi

  # 2b. alsa-tools safeguard: keep if local systemd/udev/modprobe audio quirks reference it
  if jq -e '.clean.pkgs | index("alsa-tools") != null' "$PLAN_FILE" >/dev/null; then
    if [[ -f /lib/firmware/hda-jack-retask.fw ]] ||
       grep -rqE "hda-verb|hdajackretask|hdsploader|envy24control" /etc/systemd /etc/udev /etc/modprobe.d 2>/dev/null; then
      log_warn "Keeping 'alsa-tools' — referenced by local audio quirks/config"
      plan_jq '.clean.pkgs |= map(select(. != "alsa-tools"))'
      issues=$((issues + 1))
    else
      log_ok "Safe to remove 'alsa-tools' (no local audio quirks reference it)"
    fi
  fi

  # 3. Reverse-dependency safeguard: never queue a package required by an installed package we're keeping
  local queued_pkgs=()
  mapfile -t queued_pkgs < <(jq -r '.clean.pkgs[]' "$PLAN_FILE")
  if (( ${#queued_pkgs[@]} > 0 )) && command -v pacman >/dev/null 2>&1; then
    declare -A drop_set=()
    local qp
    for qp in "${queued_pkgs[@]}"; do
      drop_set[$qp]=1
    done

    declare -A req_by=()
    local cur_name="" line val
    while IFS= read -r line; do
      case "$line" in
        Name\ *)
          cur_name="${line#*: }"
          ;;
        Required\ By\ *)
          val="${line#*: }"
          [[ "$val" != "None" ]] && req_by[$cur_name]="$val"
          ;;
      esac
    done < <(LC_ALL=C pacman -Qi "${queued_pkgs[@]}" 2>/dev/null || true)

    # Fixed-point pass: if keeping a package means another queued package is now required, keep that too
    local changed="true" blocked_pkgs=()
    while [[ "$changed" == "true" ]]; do
      changed="false"
      for qp in "${queued_pkgs[@]}"; do
        [[ -n "${drop_set[$qp]:-}" ]] || continue
        local blockers=() r
        for r in ${req_by[$qp]:-}; do
          if [[ -z "${drop_set[$r]:-}" ]]; then
            blockers+=("$r")
          fi
        done
        if (( ${#blockers[@]} > 0 )); then
          unset 'drop_set[$qp]'
          blocked_pkgs+=("$qp")
          log_warn "Keeping '$qp' — required by installed package(s): ${blockers[*]}"
          issues=$((issues + 1))
          changed="true"
        fi
      done
    done

    if (( ${#blocked_pkgs[@]} > 0 )); then
      local blocked_j
      blocked_j="$(printf '%s\n' "${blocked_pkgs[@]}" | jq -R 'select(length > 0)' | jq -s .)"
      plan_jq --argjson b "$blocked_j" '.clean.pkgs |= map(select(. as $x | ($b | index($x)) == null))'
    fi
  fi

  if (( issues == 0 )); then
    log_ok "All safeguard checks passed"
  fi
  _rail
}

plan_has_actions() {
  jq -e '
    (.clean.pkgs | length) +
    (.clean.webapps | length) +
    (.clean.tuis | length) +
    (.clean.launchers | length) +
    (.apps.install | length) +
    (.apps.aur | length) +
    (.apps.curated | length) +
    (.apps.scripts | length) +
    (.apps.plugins | length) +
    (.defaults | length) +
    (.keybindings | length) +
    (.dotfiles | length) +
    (.dotfiles_tweaks | length) +
    ([.branding[] | select(. == true)] | length)
    > 0
  ' "$PLAN_FILE" >/dev/null
}

_join_comma() {
  local out="" item
  for item in "$@"; do
    out="${out:+$out, }$item"
  done
  printf '%s' "$out"
}

print_plan_summary() {
  log_header "Planned changes"

  local items
  # Install
  mapfile -t items < <(jq -r '.apps.install[]' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_info "Install (repo):   $(_join_comma "${items[@]}")"
  mapfile -t items < <(jq -r '.apps.aur[]' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_info "Install (AUR):    $(_join_comma "${items[@]}")"
  mapfile -t items < <(jq -r '.apps.curated[]' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_info "Install (omarchy): $(_join_comma "${items[@]}")"
  mapfile -t items < <(jq -r '.apps.scripts[].name' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_info "Install (script):  $(_join_comma "${items[@]}")"
  mapfile -t items < <(jq -r '.apps.plugins[].name' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_info "Install (plugin):  $(_join_comma "${items[@]}")"

  # Defaults & Keybindings
  while IFS=$'\t' read -r k v; do
    [[ -n "$k" ]] && log_info "Set default $k -> $v"
  done < <(jq -r '.defaults | to_entries[] | "\(.key)\t\(.value)"' "$PLAN_FILE")
  mapfile -t items < <(jq -r '.keybindings[]' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_info "Keybindings:      $(_join_comma "${items[@]}")"

  # Removals
  mapfile -t items < <(jq -r '.clean.pkgs[]' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_warn "Remove packages:  $(_join_comma "${items[@]}")"
  mapfile -t items < <(jq -r '.clean.webapps[]' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_warn "Remove web apps:  $(_join_comma "${items[@]}")"
  mapfile -t items < <(jq -r '.clean.tuis[]' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_warn "Remove TUIs:      $(_join_comma "${items[@]}")"
  mapfile -t items < <(jq -r '.clean.launchers[]' "$PLAN_FILE")
  (( ${#items[@]} > 0 )) && log_warn "Remove launchers: $(_join_comma "${items[@]}")"

  # Dotfiles & Hyprland tweaks
  mapfile -t items < <(jq -r '.dotfiles[]' "$PLAN_FILE")
  if (( ${#items[@]} > 0 )); then
    log_info "Link dotfiles:    $(_join_comma "${items[@]}")"
  fi
  local tweak_count
  tweak_count="$(jq -r '.dotfiles_tweaks | length' "$PLAN_FILE")"
  if (( tweak_count > 0 )); then
    while IFS=$'\t' read -r k v; do
      log_info "Hyprland tweak:   $k = $v"
    done < <(jq -r '.dotfiles_tweaks | to_entries[] | "\(.key)\t\(.value)"' "$PLAN_FILE")
  fi

  # Branding
  local brand_parts=()
  [[ "$(jq -r '.branding.about' "$PLAN_FILE")" == "true" ]] && brand_parts+=("about.txt")
  [[ "$(jq -r '.branding.screensaver' "$PLAN_FILE")" == "true" ]] && brand_parts+=("screensaver.txt")
  local needs_sudo="false"
  if [[ "$(jq -r '.branding.limine' "$PLAN_FILE")" == "true" ]]; then
    brand_parts+=("Limine")
    needs_sudo="true"
  fi
  if [[ "$(jq -r '.branding.plymouth' "$PLAN_FILE")" == "true" ]]; then
    brand_parts+=("Plymouth")
    needs_sudo="true"
  fi
  if [[ "$(jq -r '.branding.greetd' "$PLAN_FILE")" == "true" ]]; then
    brand_parts+=("greetd")
    needs_sudo="true"
  fi
  if (( ${#brand_parts[@]} > 0 )); then
    local suffix=""
    [[ "$needs_sudo" == "true" ]] && suffix=" (requires sudo + boot rebuild)"
    log_info "Branding:         $(_join_comma "${brand_parts[@]}")${suffix}"
  fi

  _rail
}
