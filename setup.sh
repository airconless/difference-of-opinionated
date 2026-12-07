#!/usr/bin/env bash
# Difference of Opinionated — unified Omarchy setup CLI (Vite+ / Nuxt / Clack style).
#
# Usage:
#   ./setup.sh                  # Interactive wizard
#   ./setup.sh check [--json]   # Read-only drift & health check (exits 1 on drift)
#   ./setup.sh capture          # Snapshot live Omarchy defaults into rice.toml
#   ./setup.sh sync             # git pull --ff-only && run interactive wizard
#   ./setup.sh <module>         # Run one module: clean|apps|defaults|dotfiles|branding
#   ./setup.sh --all            # Run all modules without module picker

set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
export REPO_DIR
export CONFIG_FILE="$REPO_DIR/rice.toml"
export DRY_RUN="false"
export JSON_OUTPUT="false"
export START_NS
START_NS="$(date +%s%N)"

RUN_ALL="false"
ASSUME_YES="false"
SUBCMD=""

KNOWN_COMMANDS=(check capture sync clean apps defaults dotfiles branding help)
KNOWN_FLAGS=(--all --dry-run --yes --config --json --help)

usage() {
  cat <<'EOF'
Difference of Opinionated — Omarchy setup CLI

Usage:
  opinionate [command] [options]

Commands:
  (none)       Interactive setup wizard (default)
  check        Read-only drift & health report against rice.toml (exits 1 on drift)
  capture      Snapshot live Omarchy defaults/theme/font into rice.toml
  sync         Pull latest git changes and launch setup
  clean        Jump directly to the interactive app cleaner
  apps         Install configured Arch, AUR, and curated apps
  defaults     Apply default browser, terminal, editor, files, dock, theme, and font
  dotfiles     Symlink dotfiles/ into ~/.config/ and validate Hyprland
  branding     Apply user & system boot/login branding

Options:
  --all              Run all modules non-interactively (YOLO profile)
  -y, --yes          Skip the final confirmation prompt
  --dry-run          Preview actions without modifying the system
  --json             Machine-readable JSON output (with 'check')
  --config <path>    Use a custom TOML config file (default: ./rice.toml)
  -h, --help         Show this help
EOF
}

_suggest() {
  local query=$1
  shift
  python3 "$REPO_DIR/lib/tui.py" suggest "$query" "$@" 2>/dev/null || true
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --all) RUN_ALL="true"; ASSUME_YES="true"; shift ;;
    -y|--yes) ASSUME_YES="true"; shift ;;
    --dry-run) export DRY_RUN="true"; shift ;;
    --json) export JSON_OUTPUT="true"; shift ;;
    --config)
      if [[ $# -lt 2 ]]; then
        echo "error: --config requires a path" >&2
        exit 2
      fi
      CONFIG_FILE="$(realpath "$2")"
      export CONFIG_FILE
      shift 2
      ;;
    --config=*)
      CONFIG_FILE="$(realpath "${1#--config=}")"
      export CONFIG_FILE
      shift
      ;;
    -h|--help|help) usage; exit 0 ;;
    check|capture|sync|clean|apps|defaults|dotfiles|branding)
      if [[ -n "$SUBCMD" ]]; then
        echo "error: unexpected extra command '$1' (already running '$SUBCMD')" >&2
        exit 2
      fi
      SUBCMD="$1"
      shift
      ;;
    -*)
      flag_name="${1%%=*}"
      suggestion="$(_suggest "$flag_name" "${KNOWN_FLAGS[@]}")"
      if [[ -n "$suggestion" ]]; then
        echo "error: unknown option '$1'. Did you mean '$suggestion'?" >&2
      else
        echo "error: unknown option '$1'. Run './setup.sh --help' for available flags." >&2
      fi
      exit 2
      ;;
    *)
      suggestion="$(_suggest "$1" "${KNOWN_COMMANDS[@]}")"
      if [[ -n "$suggestion" ]]; then
        echo "error: unknown command '$1'. Did you mean '$suggestion'?" >&2
      else
        echo "error: unknown command '$1'. Try: check, capture, sync, clean, apps, defaults, dotfiles, branding." >&2
      fi
      exit 2
      ;;
  esac
done

for dep in jq python3; do
  if ! command -v "$dep" >/dev/null 2>&1; then
    echo "error: missing required tool '$dep'" >&2
    exit 1
  fi
done

# shellcheck source=lib/common.sh
source "$REPO_DIR/lib/common.sh"
_ensure_cfg_json

PLAN_FILE="$(mktemp --suffix=.json)"
export PLAN_FILE
INSTALLED_PKGS_FILE="$(mktemp --suffix=.pkgs)"
export INSTALLED_PKGS_FILE
APPLIED="false"
HYPR_REVERTED="false"
SUDO_KEEPALIVE_PID=""

_revert_hypr_preview() {
  if [[ "$HYPR_REVERTED" == "true" ]]; then
    return 0
  fi
  if command -v hyprctl >/dev/null 2>&1 && [[ -f "$PLAN_FILE" ]]; then
    if (( $(jq -r '.dotfiles_tweaks | length' "$PLAN_FILE" 2>/dev/null || echo 0) > 0 )); then
      hyprctl reload >/dev/null 2>&1 || true
      HYPR_REVERTED="true"
      return 0
    fi
  fi
  return 1
}

_cleanup() {
  if [[ -n "${SUDO_KEEPALIVE_PID:-}" ]]; then
    kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
  fi
  if [[ "$APPLIED" != "true" ]]; then
    _revert_hypr_preview || true
  fi
  rm -f "$PLAN_FILE" "$INSTALLED_PKGS_FILE"
}

_plan_needs_sudo() {
  if jq -e '
    (.apps.install | length) > 0
    or (.apps.aur | length) > 0
    or (.apps.curated | length) > 0
    or (.apps.scripts | length) > 0
    or (.clean.pkgs | length) > 0
    or (.branding.limine == true)
    or (.branding.plymouth == true)
    or (.branding.greetd == true)
  ' "$PLAN_FILE" >/dev/null 2>&1; then
    return 0
  fi
  local fm
  fm="$(jq -r '.defaults.files // empty' "$PLAN_FILE" 2>/dev/null || true)"
  if [[ -n "$fm" ]] && ! pacman -Qi "$fm" >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

_start_sudo_keepalive() {
  if ! sudo -n true 2>/dev/null; then
    log_info "This run needs sudo — enter your password once to run unattended"
    sudo -v
    _rail
  fi
  (
    sleep_pid=""
    trap '[[ -n "$sleep_pid" ]] && kill "$sleep_pid" 2>/dev/null; exit 0' INT TERM
    while kill -0 "$$" 2>/dev/null; do
      sudo -n true 2>/dev/null || exit 0
      sleep 50 &
      sleep_pid=$!
      wait "$sleep_pid" 2>/dev/null || exit 0
      sleep_pid=""
    done
  ) &
  SUDO_KEEPALIVE_PID=$!
}

_on_signal() {
  local sig=$1
  # Restore cursor visibility & line wrap in case interrupted mid-TUI/spinner
  [[ -t 1 ]] && printf '\033[?7h\033[?25h\n'
  if [[ "$JSON_OUTPUT" != "true" ]]; then
    ui_outro "Cancelled."
  fi
  if [[ "$sig" == "INT" ]]; then
    exit 130
  fi
  exit 143
}

trap _cleanup EXIT
trap '_on_signal INT' INT
trap '_on_signal TERM' TERM

plan_init "$PLAN_FILE"

# shellcheck source=lib/safeguard.sh
source "$REPO_DIR/lib/safeguard.sh"

MODULES=(
  "10-clean.sh|Clean apps|interactive picker with preselected defaults"
  "15-apps.sh|Install apps|Arch, AUR, and curated Omarchy installers"
  "20-defaults.sh|Defaults|browser, terminal, editor, files, dock, keybindings"
  "30-dotfiles.sh|Dotfiles|symlink ~/.config overrides & reload Hyprland"
  "40-branding.sh|Branding|about, screensaver, Limine, Plymouth, greetd"
)

cli_title="$(cfg_get '.meta.title')"
cli_title="${cli_title:-Difference of Opinionated}"
meta=""
[[ "$DRY_RUN" == "true" ]] && meta="dry-run"

if [[ -t 1 && "$JSON_OUTPUT" != "true" && "$RUN_ALL" != "true" && "$SUBCMD" != "check" && "$SUBCMD" != "capture" ]]; then
  clear 2>/dev/null || true
fi
ui_intro \
  "it's not wrong, it's just a" \
  "$cli_title" \
  "Select what you would like to edit and we'll walk you through each one by one." \
  "$meta"

# Handle utility subcommands
case "$SUBCMD" in
  check)
    exec "$REPO_DIR/modules/check.sh"
    ;;
  capture)
    "$REPO_DIR/modules/capture.sh"
    _rail
    ui_outro "Captured!"
    exit 0
    ;;
  sync)
    log_header "Syncing repository"
    if [[ -d "$REPO_DIR/.git" ]]; then
      run_cmd git -C "$REPO_DIR" pull --ff-only
      log_ok "Repository up to date"
    else
      log_warn "Not a git repo yet — skipping git pull"
    fi
    _rail
    SUBCMD=""
    ;;
esac

# Resolve modules to run
SELECTED=()
GUIDED="false"
YOLO="false"
export AUTO_PLAN="false"
case "$SUBCMD" in
  clean)    SELECTED=("10-clean.sh") ;;
  apps)     SELECTED=("15-apps.sh") ;;
  defaults) SELECTED=("20-defaults.sh") ;;
  dotfiles) SELECTED=("30-dotfiles.sh") ;;
  branding) SELECTED=("40-branding.sh") ;;
  "")
    if [[ "$RUN_ALL" == "true" ]]; then
      export AUTO_PLAN="true"
      for entry in "${MODULES[@]}"; do
        SELECTED+=("${entry%%|*}")
      done
    elif [[ ! -t 0 ]]; then
      if [[ "$DRY_RUN" == "true" ]]; then
        export AUTO_PLAN="true"
        for entry in "${MODULES[@]}"; do
          SELECTED+=("${entry%%|*}")
        done
      else
        log_err "Non-interactive terminal detected. Pass --all, --dry-run, or a subcommand (e.g. 'check')."
        exit 2
      fi
    else
      yolo_hint="configure setup how I recommend"
      if [[ "$(cfg_bool '.meta.customized')" == "true" ]]; then
        yolo_hint="re-apply your saved configuration"
      fi

      mode_rc=0
      mode="$(
        ui_select "How would you like to set up?" \
          "Guided setup (recommended)" \
          "Guided setup (recommended)" \
          "YOLO mode::${yolo_hint}" \
          "Dry run::do a dry run to see how the tool works, makes 0 changes to your system"
      )" || mode_rc=$?

      if (( mode_rc == 130 )) || [[ -z "$mode" ]]; then
        ui_outro "Cancelled."
        (( mode_rc == 130 )) && exit 130
        exit 0
      fi

      case "$mode" in
        "Guided setup (recommended)")
          GUIDED="true"
          for entry in "${MODULES[@]}"; do
            SELECTED+=("${entry%%|*}")
          done
          ;;
        "YOLO mode")
          YOLO="true"
          export AUTO_PLAN="true"
          for entry in "${MODULES[@]}"; do
            SELECTED+=("${entry%%|*}")
          done
          ;;
        "Dry run")
          export DRY_RUN="true"
          GUIDED="true"
          for entry in "${MODULES[@]}"; do
            SELECTED+=("${entry%%|*}")
          done
          ;;
      esac
    fi
    ;;
esac

# Phase 1: Walk through every selected module and collect choices (no changes yet)
for mod in "${SELECTED[@]}"; do
  script="$REPO_DIR/modules/$mod"
  if [[ ! -x "$script" ]]; then
    log_warn "Skipping non-executable module: $mod"
    continue
  fi
  mod_rc=0
  "$script" --plan || mod_rc=$?
  if (( mod_rc == 130 )); then
    if _revert_hypr_preview; then
      log_ok "Reverted live Hyprland preview back to your saved config"
      _rail
    fi
    ui_outro "Cancelled."
    exit 130
  elif (( mod_rc != 0 )); then
    exit "$mod_rc"
  fi
  _rail
done

# Phase 2: Cross-module safeguard check
run_safeguards

if ! plan_has_actions; then
  ui_outro "Nothing to change — already up to date!"
  exit 0
fi

# Phase 3: Print execution plan and ask for final confirmation
print_plan_summary

if [[ "$DRY_RUN" == "true" ]]; then
  if _revert_hypr_preview; then
    log_ok "Reverted live Hyprland preview back to your saved config"
    _rail
  fi
  ui_outro "Dry-run complete — no changes were made"
  exit 0
fi

if [[ "$ASSUME_YES" != "true" ]]; then
  if [[ ! -t 0 ]]; then
    log_err "Non-interactive terminal detected. Re-run with --yes (-y) or --all to apply changes."
    exit 2
  fi
  if ! ui_confirm "Apply all planned changes now?"; then
    if _revert_hypr_preview; then
      log_ok "Reverted live Hyprland preview back to your saved config"
      _rail
    fi
    ui_outro "Cancelled — no changes were made."
    exit 0
  fi
  _rail
fi

# Phase 4: Execute in safe order (install & switch defaults BEFORE removing old apps)
if _plan_needs_sudo; then
  _start_sudo_keepalive
fi

APPLIED="true"
APPLY_ORDER=(
  "15-apps.sh"
  "20-defaults.sh"
  "10-clean.sh"
  "30-dotfiles.sh"
  "40-branding.sh"
)

for mod in "${APPLY_ORDER[@]}"; do
  script="$REPO_DIR/modules/$mod"
  [[ -x "$script" ]] || continue
  "$script" --apply
done
_rail

# Save the user's choices into rice.toml so future YOLO mode runs re-apply their setup
if [[ "$DRY_RUN" != "true" && "$YOLO" != "true" ]]; then
  python3 "$REPO_DIR/lib/save-profile.py" "$CONFIG_FILE" "$PLAN_FILE"
  log_ok "Saved your configuration to $(basename "$CONFIG_FILE") for future YOLO runs"
  _rail
fi

ui_outro "All done! Saved in $(basename "$CONFIG_FILE")"
