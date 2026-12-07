#!/usr/bin/env bash
# Module 10: Interactive preinstall cleaner (--plan collects choices, --apply drops them).

set -euo pipefail
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"

MODE="${1:-both}"
APP_DIR="$HOME/.local/share/applications"

do_plan() {
  log_header "Clean preinstalls"

  if [[ ! -t 0 && "$DRY_RUN" != "true" ]]; then
    log_warn "No interactive TTY; skipping app removal (apps are never auto-removed)"
    return 0
  fi

  # User-facing preinstalled packages shipped in Omarchy 4.6.0rc3-1
  # (excludes critical desktop/system plumbing like hyprland, quickshell, greetd, etc.)
  local OMARCHY_PREINSTALL_PKGS=(
    aether cliamp libreoffice-fresh pinta obsidian omacut monologue omacalc
    omawrite hype signed fantasi flowtunes
    google-chrome foot folio plain omaview papers superwhisper-bin localsend
    gnome-disk-utility disktree-bin omasnap gpu-screen-recorder gliff
    system-config-printer
    neovim omarchy-nvim lazygit lazydocker btop herdr tmux fastfetch
    pi-coding-agent omarchy-local-ai docker podman playwright-cli yt-dlp tobi-try
  )

  # Earlier-release / curated Omarchy apps: shown ONLY if currently installed
  # (never clutter the "Already removed" section on fresh installs)
  local OMARCHY_OPTIONAL_PKGS=(
    obs-studio mpv alacritty kitty signal-desktop spotify
    1password-beta 1password-cli kdenlive xournalpp typora
    discord brave-bin chromium ghostty zed tailscale
  )

  mapfile -t preselect_pkgs < <(cfg_list '.clean.preselect_packages')
  mapfile -t extra_pkgs < <(cfg_list '.clean.extra_packages')
  mapfile -t preselect_webapps < <(cfg_list '.clean.preselect_webapps')
  mapfile -t preselect_launchers < <(cfg_list '.clean.preselect_launchers')
  mapfile -t preselect_tuis < <(cfg_list '.clean.preselect_tuis')

  in_list() {
    local needle=$1; shift
    local item
    for item in "$@"; do
      [[ "$item" == "*" || "$item" == "$needle" ]] && return 0
    done
    return 1
  }

  declare -A seen_pkg=()
  local candidate_pkgs=()
  local optional_pkgs=()
  local pkg
  for pkg in "${OMARCHY_PREINSTALL_PKGS[@]}" "${preselect_pkgs[@]}"; do
    [[ -n "$pkg" && -z "${seen_pkg[$pkg]:-}" ]] || continue
    seen_pkg[$pkg]=1
    candidate_pkgs+=("$pkg")
  done
  for pkg in "${OMARCHY_OPTIONAL_PKGS[@]}" "${extra_pkgs[@]}"; do
    [[ -n "$pkg" && -z "${seen_pkg[$pkg]:-}" ]] || continue
    seen_pkg[$pkg]=1
    optional_pkgs+=("$pkg")
  done

  declare -A PKG_DESC=(
    [aether]="theme & palette editor"
    [cliamp]="terminal music player TUI"
    [libreoffice-fresh]="office suite"
    [pinta]="image editor"
    [obsidian]="notes & knowledge base"
    [omacut]="video trimmer"
    [monologue]="webcam recorder"
    [omacalc]="calculator"
    [omawrite]="markdown editor"
    [hype]="presentations"
    [signed]="PDF signing"
    [fantasi]="local AI image & media studio"
    [flowtunes]="endless local AI music"
    [google-chrome]="default web browser (Google Chrome)"
    [foot]="default terminal emulator"
    [folio]="default file manager"
    [plain]="default GUI text editor"
    [omaview]="default image, video & music viewer"
    [papers]="default PDF viewer"
    [superwhisper-bin]="voice dictation app"
    [localsend]="local network file sharing"
    [gnome-disk-utility]="GNOME Disks utility"
    [disktree-bin]="visual disk usage analyzer"
    [omasnap]="screenshot & annotation tool"
    [gpu-screen-recorder]="GPU-accelerated screen recorder"
    [gliff]="Hyprland remote desktop over SSH"
    [alsa-tools]="legacy sound card tools (Envy24, HDAJackRetask, HDSP)"
    [system-config-printer]="printer configuration GUI"
    [neovim]="Neovim terminal editor"
    [omarchy-nvim]="Omarchy LazyVim config for Neovim"
    [lazygit]="terminal Git TUI"
    [lazydocker]="terminal Docker TUI"
    [btop]="Activity Monitor / system resource TUI"
    [herdr]="terminal workspace manager for AI agents"
    [tmux]="terminal multiplexer (not needed for herdr)"
    [fastfetch]="system info fetcher"
    [pi-coding-agent]="Pi terminal coding agent"
    [omarchy-local-ai]="local AI model runner & recipes"
    [docker]="Docker container engine"
    [podman]="Podman rootless container engine"
    [playwright-cli]="browser automation CLI"
    [yt-dlp]="video & audio downloader CLI"
    [tobi-try]="scratch directory manager (try)"
    [obs-studio]="OBS Studio streaming & recording"
    [mpv]="minimal media player"
    [alacritty]="Alacritty terminal emulator"
    [kitty]="Kitty terminal emulator"
    [ghostty]="Ghostty terminal emulator"
    [signal-desktop]="Signal encrypted messaging"
    [spotify]="Spotify desktop client"
    [discord]="Discord chat client"
    [brave-bin]="Brave web browser"
    [chromium]="Chromium web browser"
    [zed]="Zed code editor"
    [tailscale]="Tailscale mesh VPN"
    [1password-beta]="1Password password manager"
    [1password-cli]="1Password CLI"
    [kdenlive]="Kdenlive video editor"
    [xournalpp]="handwriting & PDF annotation"
    [typora]="Markdown editor"
  )

  pkg_description() {
    local p=$1
    if [[ -n "${PKG_DESC[$p]:-}" ]]; then
      printf '%s' "${PKG_DESC[$p]}"
      return 0
    fi
    pacman -Qi "$p" 2>/dev/null | sed -n 's/^Description[[:space:]]*:[[:space:]]*//p' | head -n 1
  }

  desktop_description() {
    local file=$1 fallback=$2 comment
    comment="$(sed -n 's/^Comment=//p' "$file" 2>/dev/null | head -n 1)"
    printf '%s' "${comment:-$fallback}"
  }

  # Use session-cached pacman -Qq snapshot
  _ensure_installed_pkgs
  declare -A installed_pkgs=()
  while IFS= read -r p; do
    [[ -n "$p" ]] && installed_pkgs[$p]=1
  done < "$INSTALLED_PKGS_FILE"

  local preselected_opts=() other_opts=() preselected=() already_removed=() label desc
  for pkg in "${candidate_pkgs[@]}"; do
    if [[ -n "${installed_pkgs[$pkg]:-}" ]]; then
      label="[pkg]    $pkg"
      desc="$(pkg_description "$pkg")"
      if in_list "$pkg" "${preselect_pkgs[@]}"; then
        preselected_opts+=("${label}${desc:+::$desc}")
        preselected+=("$label")
      else
        other_opts+=("${label}${desc:+::$desc}")
      fi
    else
      desc="$(pkg_description "$pkg")"
      already_removed+=("!disabled![pkg]    $pkg::${desc:+$desc · }already removed")
    fi
  done

  for pkg in "${optional_pkgs[@]}"; do
    if [[ -n "${installed_pkgs[$pkg]:-}" ]]; then
      label="[pkg]    $pkg"
      desc="$(pkg_description "$pkg")"
      other_opts+=("${label}${desc:+::$desc}")
    fi
  done

  if [[ -d "$APP_DIR" ]]; then
    local file name
    while IFS= read -r -d '' file; do
      name="$(basename "$file" .desktop)"
      if grep -qE "Exec=omarchy-launch-webapp|Exec=omarchy-webapp-handler" "$file" 2>/dev/null; then
        label="[webapp] $name"
        desc="$(desktop_description "$file" "web app")"
        if in_list "$name" "${preselect_webapps[@]}"; then
          preselected_opts+=("${label}::${desc}")
          preselected+=("$label")
        else
          other_opts+=("${label}::${desc}")
        fi
      elif grep -q "Exec=xdg-terminal-exec --app-id=TUI\." "$file" 2>/dev/null; then
        label="[tui]    $name"
        desc="$(desktop_description "$file" "terminal app")"
        if in_list "$name" "${preselect_tuis[@]}"; then
          preselected_opts+=("${label}::${desc}")
          preselected+=("$label")
        else
          other_opts+=("${label}::${desc}")
        fi
      elif in_list "$name" "${preselect_launchers[@]}"; then
        label="[app]    $name"
        desc="$(desktop_description "$file" "app launcher")"
        preselected_opts+=("${label}::${desc}")
        preselected+=("$label")
      fi
    done < <(find "$APP_DIR" -maxdepth 1 -name "*.desktop" -print0 2>/dev/null | sort -z)
  fi

  local options=("${preselected_opts[@]}" "${other_opts[@]}")
  local installed_count=${#options[@]}
  if (( installed_count == 0 )); then
    log_ok "No removable preinstalls, web apps, or TUIs found"
    return 0
  fi

  if (( ${#already_removed[@]} > 0 )); then
    options+=("!heading!Already removed" "${already_removed[@]}")
  fi

  local chosen=()
  if [[ "${AUTO_PLAN:-false}" == "true" ]]; then
    log_info "Auto-queuing ${#preselected[@]} preselected item(s)"
    chosen=("${preselected[@]}")
  elif [[ "$DRY_RUN" == "true" && ! -t 0 ]]; then
    log_info "dry-run: found $installed_count installed, ${#already_removed[@]} already removed; ${#preselected[@]} preselected"
    chosen=("${preselected[@]}")
  else
    local selected_csv=""
    if (( ${#preselected[@]} > 0 )); then
      selected_csv="$(IFS=,; echo "${preselected[*]}")"
    fi
    local picker_out="" picker_rc=0
    picker_out="$(ui_choose "Select apps to REMOVE" "$selected_csv" "${options[@]}")" || picker_rc=$?
    (( picker_rc == 130 )) && exit 130
    chosen=()
    if [[ -n "$picker_out" ]]; then
      mapfile -t chosen <<< "$picker_out"
    fi
  fi

  if (( ${#chosen[@]} == 0 )); then
    plan_jq '.meta.clean_ran = true'
    log_info "Nothing queued for removal"
    return 0
  fi

  local chosen_pkgs=() chosen_webapps=() chosen_tuis=() chosen_launchers=()
  local item
  for item in "${chosen[@]}"; do
    case "$item" in
      "[pkg]    "*) chosen_pkgs+=("${item#"[pkg]    "}") ;;
      "[webapp] "*) chosen_webapps+=("${item#"[webapp] "}") ;;
      "[tui]    "*) chosen_tuis+=("${item#"[tui]    "}") ;;
      "[app]    "*) chosen_launchers+=("${item#"[app]    "}") ;;
    esac
  done

  local pkgs_j webapps_j tuis_j launchers_j
  pkgs_j="$(printf '%s\n' "${chosen_pkgs[@]}" | jq -R 'select(length > 0)' | jq -s .)"
  webapps_j="$(printf '%s\n' "${chosen_webapps[@]}" | jq -R 'select(length > 0)' | jq -s .)"
  tuis_j="$(printf '%s\n' "${chosen_tuis[@]}" | jq -R 'select(length > 0)' | jq -s .)"
  launchers_j="$(printf '%s\n' "${chosen_launchers[@]}" | jq -R 'select(length > 0)' | jq -s .)"

  plan_jq \
    --argjson pkgs "$pkgs_j" \
    --argjson webapps "$webapps_j" \
    --argjson tuis "$tuis_j" \
    --argjson launchers "$launchers_j" \
    '.meta.clean_ran = true
     | .clean.pkgs += $pkgs
     | .clean.webapps += $webapps
     | .clean.tuis += $tuis
     | .clean.launchers += $launchers'
  log_info "Queued ${#chosen[@]} item(s) for removal"
}

do_apply() {
  mapfile -t pkgs_to_drop < <(jq -r '.clean.pkgs[]' "$PLAN_FILE")
  mapfile -t webapps_to_drop < <(jq -r '.clean.webapps[]' "$PLAN_FILE")
  mapfile -t tuis_to_drop < <(jq -r '.clean.tuis[]' "$PLAN_FILE")
  mapfile -t launchers_to_drop < <(jq -r '.clean.launchers[]' "$PLAN_FILE")

  if (( ${#pkgs_to_drop[@]} + ${#webapps_to_drop[@]} + ${#tuis_to_drop[@]} + ${#launchers_to_drop[@]} == 0 )); then
    return 0
  fi

  log_header "Clean preinstalls"

  if (( ${#pkgs_to_drop[@]} > 0 )); then
    log_info "Dropping packages: ${pkgs_to_drop[*]}"
    if ! run_cmd omarchy pkg drop "${pkgs_to_drop[@]}"; then
      log_warn "Batch package removal failed — retrying individually so remaining packages still apply"
      local p
      for p in "${pkgs_to_drop[@]}"; do
        if ! run_cmd omarchy pkg drop "$p"; then
          log_warn "Skipped '$p' (could not be removed due to dependencies)"
        fi
      done
    fi
  fi

  local app tui
  for app in "${webapps_to_drop[@]}"; do
    log_info "Removing web app: $app"
    run_cmd omarchy webapp remove "$app"
  done

  for tui in "${tuis_to_drop[@]}"; do
    log_info "Removing TUI: $tui"
    run_cmd omarchy tui remove "$tui"
  done

  if (( ${#launchers_to_drop[@]} > 0 )); then
    for app in "${launchers_to_drop[@]}"; do
      log_info "Removing launcher: $app"
      run_cmd rm -f "$APP_DIR/$app.desktop"
    done
    if command -v update-desktop-database >/dev/null 2>&1; then
      run_cmd update-desktop-database "$APP_DIR"
    fi
  fi

  log_ok "Cleanup finished"
}

case "$MODE" in
  --plan)  do_plan ;;
  --apply) do_apply ;;
  both)    do_plan; do_apply ;;
  *) echo "Unknown mode: $MODE" >&2; exit 1 ;;
esac
