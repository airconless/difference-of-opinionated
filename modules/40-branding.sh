#!/usr/bin/env bash
# Module 40: TAAG-style interactive Branding studio + user & system boot/login/startup/shutdown branding
# (Limine, Plymouth, greetd, startup cover + pacman hook).

set -euo pipefail
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"

MODE="${1:-both}"

_theme_accent() {
  local accent
  accent="$(cfg_get '.branding.plymouth_accent')"
  if [[ -z "$accent" && -f /var/lib/omarchy/login/colors ]]; then
    accent="$(sed -n 's/^accent=//p' /var/lib/omarchy/login/colors | tr -d '#[:space:]')"
  fi
  printf '%s' "${accent:-7d82d9}"
}

do_plan() {
  log_header "Branding"

  local brand_name bootloader_title font_name style palette art_file
  brand_name="$(cfg_get '.meta.name')"
  brand_name="${brand_name:-chaz}"
  bootloader_title="$(cfg_get '.meta.bootloader_title')"
  font_name="$(cfg_get '.branding.font')"
  font_name="${font_name:-Delta Corps Priest 1}"
  style="$(cfg_get '.branding.style')"
  style="${style:-5-band}"
  palette="$(cfg_get '.branding.palette')"
  palette="${palette:-theme}"

  art_file="$HOME/.config/omarchy/branding/screensaver.txt"
  [[ -f "$art_file" ]] || art_file="$REPO_DIR/branding/screensaver.txt"

  # Interactive TAAG-style Branding studio in Guided / Dry-run TTY mode
  if [[ "${AUTO_PLAN:-false}" != "true" && -t 0 ]]; then
    local enabled=()
    [[ "$(cfg_bool '.branding.screensaver')" == "true" ]] && enabled+=("screensaver")
    [[ "$(cfg_bool '.branding.about')" == "true" ]] && enabled+=("about")
    [[ "$(cfg_bool '.branding.limine')" == "true" ]] && enabled+=("limine")
    [[ "$(cfg_bool '.branding.plymouth')" == "true" ]] && enabled+=("plymouth")
    [[ "$(cfg_bool '.branding.greetd')" == "true" ]] && enabled+=("greetd")
    local enabled_csv=""
    (( ${#enabled[@]} > 0 )) && enabled_csv="$(IFS=,; echo "${enabled[*]}")"

    local res_json="" picker_rc=0
    res_json="$(python3 "$REPO_DIR/lib/branding-picker.py" "$brand_name" "$art_file" "$(_theme_accent)" "$style" "$palette" "$enabled_csv" "$font_name")" || picker_rc=$?
    (( picker_rc == 130 )) && exit 130
    if [[ -n "$res_json" ]]; then
      plan_jq --argjson b "$res_json" '.branding = (.branding + $b)'
      log_info "Queued branding studio settings"
    fi
    return 0
  fi

  # YOLO / non-TTY mode: plan from rice.toml
  plan_jq --arg s "$style" --arg p "$palette" --arg t "$brand_name" \
    '.branding.style = $s | .branding.palette = $p | .branding.text = $t'

  if [[ "$(cfg_bool '.branding.about')" == "true" ]]; then
    if [[ -L "$HOME/.config/omarchy/branding/about.txt" && "$(readlink -f "$HOME/.config/omarchy/branding/about.txt")" == "$(readlink -f "$REPO_DIR/branding/about.txt")" ]]; then
      log_ok "about.txt already linked"
    else
      plan_jq '.branding.about = true'
      log_info "Queued user branding: about.txt"
    fi
  fi

  if [[ "$(cfg_bool '.branding.screensaver')" == "true" ]]; then
    if [[ -L "$HOME/.config/omarchy/branding/screensaver.txt" && "$(readlink -f "$HOME/.config/omarchy/branding/screensaver.txt")" == "$(readlink -f "$REPO_DIR/branding/screensaver.txt")" ]]; then
      log_ok "screensaver.txt already linked"
    else
      plan_jq '.branding.screensaver = true'
      log_info "Queued user branding: screensaver.txt"
    fi
  fi

  if [[ "$(cfg_bool '.branding.limine')" == "true" && -f /etc/default/limine ]]; then
    if [[ -f /boot/limine.conf ]] && grep -q "^interface_branding: $bootloader_title$" /boot/limine.conf 2>/dev/null; then
      log_ok "Limine already set to '$bootloader_title'"
    else
      plan_jq '.branding.limine = true'
      log_info "Queued Limine branding -> '$bootloader_title'"
    fi
  fi

  if [[ "$(cfg_bool '.branding.plymouth')" == "true" && -d /usr/share/plymouth/themes/omarchy ]]; then
    if [[ -f /etc/plymouth/plymouthd.conf ]] && grep -q "^Theme=$brand_name$" /etc/plymouth/plymouthd.conf 2>/dev/null; then
      log_ok "Plymouth theme already '$brand_name'"
    else
      plan_jq '.branding.plymouth = true'
      log_info "Queued Plymouth theme -> '$brand_name'"
    fi
  fi

  if [[ "$(cfg_bool '.branding.greetd')" == "true" && -d /usr/share/omarchy/default/splash ]]; then
    if [[ -f /etc/greetd/config.toml ]] &&
       grep -q "/usr/local/share/${brand_name}-splash/greeter" /etc/greetd/config.toml 2>/dev/null &&
       [[ -f "/etc/pacman.d/hooks/85-${brand_name}-branding.hook" ]] &&
       cmp -s "/usr/local/share/${brand_name}-splash/ui/Logo.qml" /usr/share/omarchy/default/splash/ui/Logo.qml 2>/dev/null; then
      log_ok "greetd & startup cover already using '${brand_name}-splash'"
    else
      plan_jq '.branding.greetd = true'
      log_info "Queued greetd & startup cover splash -> '${brand_name}-splash'"
    fi
  fi
}

do_apply() {
  local do_about do_screensaver do_limine do_plymouth do_greetd
  do_about="$(jq -r '.branding.about // false' "$PLAN_FILE")"
  do_screensaver="$(jq -r '.branding.screensaver // false' "$PLAN_FILE")"
  do_limine="$(jq -r '.branding.limine // false' "$PLAN_FILE")"
  do_plymouth="$(jq -r '.branding.plymouth // false' "$PLAN_FILE")"
  do_greetd="$(jq -r '.branding.greetd // false' "$PLAN_FILE")"

  if [[ "$do_about" != "true" && "$do_screensaver" != "true" && "$do_limine" != "true" && "$do_plymouth" != "true" && "$do_greetd" != "true" ]]; then
    return 0
  fi

  log_header "Branding"

  local brand_text brand_slug bootloader_title os_name style palette custom_art
  brand_text="$(jq -r '.branding.text // empty' "$PLAN_FILE")"
  brand_text="${brand_text:-$(cfg_get '.meta.name')}"
  brand_text="${brand_text:-chaz}"
  brand_slug="$(printf '%s' "$brand_text" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g; s/^-*//; s/-*$//')"
  brand_slug="${brand_slug:-chaz}"

  os_name="$brand_text"
  bootloader_title="$brand_text"
  style="$(jq -r '.branding.style // "5-band"' "$PLAN_FILE")"
  palette="$(jq -r '.branding.palette // "theme"' "$PLAN_FILE")"
  custom_art="$(jq -r '.branding.art // empty' "$PLAN_FILE")"

  # If the user generated new ASCII art in the branding studio, save it to branding/
  if [[ -n "$custom_art" ]]; then
    if [[ "$do_screensaver" == "true" ]]; then
      if [[ "$DRY_RUN" != "true" ]]; then
        printf '%s\n' "$custom_art" > "$REPO_DIR/branding/screensaver.txt"
      fi
      link_config "$REPO_DIR/branding/screensaver.txt" "$HOME/.config/omarchy/branding/screensaver.txt"
    fi
    if [[ "$do_about" == "true" ]]; then
      if [[ "$DRY_RUN" != "true" ]]; then
        printf '%s\n' "$custom_art" > "$REPO_DIR/branding/about.txt"
      fi
      link_config "$REPO_DIR/branding/about.txt" "$HOME/.config/omarchy/branding/about.txt"
    fi
  else
    [[ "$do_about" == "true" ]] && link_config "$REPO_DIR/branding/about.txt" "$HOME/.config/omarchy/branding/about.txt"
    [[ "$do_screensaver" == "true" ]] && link_config "$REPO_DIR/branding/screensaver.txt" "$HOME/.config/omarchy/branding/screensaver.txt"
  fi

  if [[ "$do_limine" != "true" && "$do_plymouth" != "true" && "$do_greetd" != "true" ]]; then
    log_ok "Branding finished"
    return 0
  fi

  local accent art_file
  _BRANDING_TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "${_BRANDING_TMP_DIR:-}"' EXIT
  local tmp_dir="$_BRANDING_TMP_DIR"

  if [[ -n "$custom_art" ]]; then
    printf '%s\n' "$custom_art" > "$tmp_dir/art.txt"
    art_file="$tmp_dir/art.txt"
  else
    art_file="$HOME/.config/omarchy/branding/screensaver.txt"
    [[ -f "$art_file" ]] || art_file="$REPO_DIR/branding/screensaver.txt"
  fi

  accent="$(_theme_accent)"
  log_info "Rendering branding ($style · $palette · accent=#$accent)"
  python3 "$REPO_DIR/branding/generate-wordmark.py" \
    --text "$art_file" \
    --style "$style" \
    --palette "$palette" \
    --accent "$accent" \
    --png "$tmp_dir/logo.png" \
    --shutdown-png "$tmp_dir/shutdown.png" \
    --qml "$tmp_dir/Logo.qml"

  if [[ "$DRY_RUN" == "true" ]]; then
    [[ "$do_limine" == "true" ]] && log_info "dry-run: update Limine ($bootloader_title / $os_name)"
    [[ "$do_plymouth" == "true" ]] && log_info "dry-run: install Plymouth theme '$brand_slug' + shutdown.png + omarchy-boot-rebuild"
    [[ "$do_greetd" == "true" ]] && log_info "dry-run: install /usr/local/share/${brand_slug}-splash, update /etc/greetd/config.toml, install Logo.qml + pacman hook 85-${brand_slug}-branding.hook"
    return 0
  fi

  if ! sudo -n true 2>/dev/null; then
    log_info "System-level branding requires sudo"
    sudo -v
  fi

  local need_boot_rebuild="false"

  if [[ "$do_limine" == "true" && -f /etc/default/limine ]]; then
    log_info "Updating Limine branding -> '$bootloader_title' / '$os_name'"
    sudo sed -i "s|^TARGET_OS_NAME=.*|TARGET_OS_NAME=\"$os_name\"|" /etc/default/limine
    if [[ -f /boot/limine.conf ]]; then
      sudo sed -i "s|^interface_branding:.*|interface_branding: $bootloader_title|" /boot/limine.conf
    fi
    need_boot_rebuild="true"
    log_ok "Limine updated"
  fi

  if [[ "$do_plymouth" == "true" && -d /usr/share/plymouth/themes/omarchy ]]; then
    local theme_dir="/usr/share/plymouth/themes/$brand_slug"
    log_info "Installing Plymouth theme at $theme_dir"
    sudo rm -rf "$theme_dir"
    sudo cp -a /usr/share/plymouth/themes/omarchy "$theme_dir"
    sudo install -m 0644 "$tmp_dir/logo.png" "$theme_dir/logo.png"
    sudo install -m 0644 "$tmp_dir/shutdown.png" "$theme_dir/shutdown.png"
    if [[ -d /var/lib/omarchy/login ]]; then
      sudo install -m 0644 "$tmp_dir/shutdown.png" /var/lib/omarchy/login/shutdown.png
    fi
    sudo mv "$theme_dir/omarchy.plymouth" "$theme_dir/${brand_slug}.plymouth"
    sudo sed -i \
      -e "s|^Name=.*|Name=$os_name|" \
      -e "s|/usr/share/plymouth/themes/omarchy|/usr/share/plymouth/themes/$brand_slug|g" \
      "$theme_dir/${brand_slug}.plymouth"
    if [[ -f /etc/plymouth/plymouthd.conf ]]; then
      sudo sed -i "s|^Theme=.*|Theme=$brand_slug|" /etc/plymouth/plymouthd.conf
    fi
    need_boot_rebuild="true"
    log_ok "Plymouth boot & shutdown theme '$brand_slug' installed"
  fi

  if [[ "$do_greetd" == "true" && -d /usr/share/omarchy/default/splash ]]; then
    local splash_dir="/usr/local/share/${brand_slug}-splash"
    local hook_file="/etc/pacman.d/hooks/85-${brand_slug}-branding.hook"
    log_info "Installing greetd & startup cover splash at $splash_dir"
    sudo rm -rf "$splash_dir"
    sudo mkdir -p "$splash_dir"
    sudo cp -a /usr/share/omarchy/default/splash/greeter "$splash_dir/greeter"
    sudo cp -a /usr/share/omarchy/default/splash/greeter.lua "$splash_dir/greeter.lua"
    sudo cp -a /usr/share/omarchy/default/splash/ui "$splash_dir/ui"
    sudo install -m 0644 "$tmp_dir/Logo.qml" "$splash_dir/ui/Logo.qml"
    sudo sed -i "s|/usr/share/omarchy/default/splash/greeter.lua|$splash_dir/greeter.lua|g" "$splash_dir/greeter"
    sudo sed -i "s|/usr/share/omarchy/default/splash/ui/greeter.qml|$splash_dir/ui/greeter.qml|g" "$splash_dir/greeter.lua"
    sudo chmod 0755 "$splash_dir/greeter"
    if [[ -f /etc/greetd/config.toml ]]; then
      sudo sed -i "s|/usr/share/omarchy/default/splash/greeter|$splash_dir/greeter|g" /etc/greetd/config.toml
    fi
    # Replace Omarchy's shared Logo.qml (used by startup-cover.qml and omarchy-splash)
    # and keep it across omarchy package upgrades via a pacman PostTransaction hook
    # ordered before 90-mkinitcpio-install / 90-omarchy-boot-splash.
    sudo install -m 0644 "$tmp_dir/Logo.qml" /usr/share/omarchy/default/splash/ui/Logo.qml
    sudo mkdir -p /etc/pacman.d/hooks
    cat <<EOF | sudo tee "$hook_file" >/dev/null
[Trigger]
Operation = Install
Operation = Upgrade
Type = Path
Target = usr/share/omarchy/default/splash/ui/Logo.qml

[Action]
Description = Restoring ${brand_slug} splash logo...
When = PostTransaction
Exec = /usr/bin/install -m 0644 ${splash_dir}/ui/Logo.qml /usr/share/omarchy/default/splash/ui/Logo.qml
EOF
    sudo chmod 0644 "$hook_file"
    log_ok "greetd, startup cover & pacman hook updated"
  fi

  if [[ "$need_boot_rebuild" == "true" ]] && command -v omarchy-boot-rebuild >/dev/null 2>&1; then
    ui_spin "Rebuilding boot image (omarchy-boot-rebuild)..." sudo omarchy-boot-rebuild
    log_ok "Boot image rebuilt"
  fi

  log_ok "Branding finished"
}

case "$MODE" in
  --plan)  do_plan ;;
  --apply) do_apply ;;
  both)    do_plan; do_apply ;;
  *) echo "Unknown mode: $MODE" >&2; exit 1 ;;
esac
