#!/usr/bin/env bash
# Shared helpers & Vite+ / Nuxt / Clack-style UI primitives.

[[ -n "${_COMMON_SH_LOADED:-}" ]] && return 0
_COMMON_SH_LOADED=1

set -euo pipefail

: "${REPO_DIR:?REPO_DIR must be set}"
: "${CONFIG_FILE:=$REPO_DIR/rice.toml}"
: "${DRY_RUN:=false}"

# Determine terminal background (dark vs light) from TERM_THEME or COLORFGBG
_term_bg() {
  local override="${TERM_THEME:-}"
  override="${override,,}"
  if [[ "$override" == "light" || "$override" == "dark" ]]; then
    printf '%s' "$override"
    return 0
  fi
  if [[ -n "${COLORFGBG:-}" ]]; then
    local last="${COLORFGBG##*;}"
    case "$last" in
      7|9|10|11|12|13|14|15) printf 'light'; return 0 ;;
    esac
  fi
  printf 'dark'
}

# Determine color support level: 0 (none), 1 (basic 16), 2 (256), 3 (24-bit truecolor)
_color_level() {
  if [[ -n "${NO_COLOR:-}" || "${TERM:-}" == "dumb" ]]; then
    printf '0'; return 0
  fi
  local force="${FORCE_COLOR:-}"
  force="${force,,}"
  if [[ "$force" == "0" || "$force" == "false" ]]; then
    printf '0'; return 0
  fi
  if [[ -z "$force" && ! -t 1 ]]; then
    printf '0'; return 0
  fi
  local ct="${COLORTERM:-}"
  ct="${ct,,}"
  if [[ "$ct" == "truecolor" || "$ct" == "24bit" ]]; then
    printf '3'; return 0
  fi
  case "${TERM:-}" in
    *256color*|*kitty*|*ghostty*|*alacritty*|*foot*) printf '2'; return 0 ;;
  esac
  printf '1'
}

_COLOR_LEVEL="$(_color_level)"
_TERM_BG="$(_term_bg)"

# Pure ANSI sequences (0ms, no subprocess spawn per line)
if (( _COLOR_LEVEL == 0 )); then
  readonly A_ACCENT="" A_MINT="" A_TEXT="" A_SUB="" A_RAIL="" A_WARN="" A_ERR="" A_BOLD="" A_RESET=""
elif (( _COLOR_LEVEL == 3 )); then
  if [[ "$_TERM_BG" == "light" ]]; then
    # Light-terminal high-contrast palette (matches Nuxt terminal-theme.ts)
    readonly A_ACCENT=$'\033[38;2;0;145;92m'
    readonly A_MINT=$'\033[38;2;0;145;92m'
    readonly A_TEXT=$'\033[38;2;15;23;42m'
    readonly A_SUB=$'\033[38;2;71;85;105m'
    readonly A_RAIL=$'\033[38;2;148;163;184m'
    readonly A_WARN=$'\033[38;2;138;90;0m'
    readonly A_ERR=$'\033[38;2;190;18;60m'
  else
    readonly A_ACCENT=$'\033[38;2;0;220;130m'
    readonly A_MINT=$'\033[38;2;0;220;130m'
    readonly A_TEXT=$'\033[38;2;248;250;252m'
    readonly A_SUB=$'\033[38;2;148;163;184m'
    readonly A_RAIL=$'\033[38;2;71;85;105m'
    readonly A_WARN=$'\033[38;2;245;158;11m'
    readonly A_ERR=$'\033[38;2;244;63;94m'
  fi
  readonly A_BOLD=$'\033[1m'
  readonly A_RESET=$'\033[0m'
elif (( _COLOR_LEVEL == 2 )); then
  if [[ "$_TERM_BG" == "light" ]]; then
    readonly A_ACCENT=$'\033[38;5;29m'
    readonly A_MINT=$'\033[38;5;29m'
    readonly A_TEXT=$'\033[38;5;16m'
    readonly A_SUB=$'\033[38;5;242m'
    readonly A_RAIL=$'\033[38;5;248m'
    readonly A_WARN=$'\033[38;5;130m'
    readonly A_ERR=$'\033[38;5;161m'
  else
    readonly A_ACCENT=$'\033[38;5;48m'
    readonly A_MINT=$'\033[38;5;48m'
    readonly A_TEXT=$'\033[38;5;255m'
    readonly A_SUB=$'\033[38;5;247m'
    readonly A_RAIL=$'\033[38;5;240m'
    readonly A_WARN=$'\033[38;5;214m'
    readonly A_ERR=$'\033[38;5;204m'
  fi
  readonly A_BOLD=$'\033[1m'
  readonly A_RESET=$'\033[0m'
else
  readonly A_ACCENT=$'\033[32m'
  readonly A_MINT=$'\033[32m'
  readonly A_TEXT=$'\033[39m'
  readonly A_SUB=$'\033[90m'
  readonly A_RAIL=$'\033[90m'
  readonly A_WARN=$'\033[33m'
  readonly A_ERR=$'\033[31m'
  readonly A_BOLD=$'\033[1m'
  readonly A_RESET=$'\033[0m'
fi

_rail() {
  printf '%s│%s\n' "$A_RAIL" "$A_RESET"
}

# Render one or more lines with the Vite+ horizontal gradient in a single awk pass:
# #41D1FF (cyan) -> #646CFF (indigo) -> #8C51FC (violet) -> #BD34FE (magenta)
_vp_gradient_lines() {
  local prefix=$1
  shift
  if (( _COLOR_LEVEL < 3 )); then
    local line
    for line in "$@"; do
      printf '%s%s%s%s%s\n' "$prefix" "$A_BOLD" "$A_ACCENT" "$line" "$A_RESET"
    done
    return 0
  fi
  printf '%s\n' "$@" | awk -v prefix="$prefix" '
    BEGIN {
      r[0]=65;  g[0]=209; b[0]=255
      r[1]=100; g[1]=108; b[1]=255
      r[2]=140; g[2]=81;  b[2]=252
      r[3]=189; g[3]=52;  b[3]=254
    }
    {
      s = $0
      n = length(s)
      printf "%s\033[1m", prefix
      for (i = 1; i <= n; i++) {
        t = (n > 1) ? (i - 1) / (n - 1) : 0
        pos = t * 3
        idx = int(pos)
        if (idx >= 3) { idx = 2; f = 1 } else { f = pos - idx }
        R = int(r[idx] + (r[idx+1] - r[idx]) * f + 0.5)
        G = int(g[idx] + (g[idx+1] - g[idx]) * f + 0.5)
        B = int(b[idx] + (b[idx+1] - b[idx]) * f + 0.5)
        printf "\033[38;2;%d;%d;%dm%s", R, G, B, substr(s, i, 1)
      }
      printf "\033[0m\n"
    }
  '
}

_term_cols() {
  local cols=""
  if [[ -n "${TERM_COLS_OVERRIDE:-}" ]]; then
    printf '%s' "$TERM_COLS_OVERRIDE"
    return 0
  fi
  if [[ -r /dev/tty ]]; then
    cols="$(stty size </dev/tty 2>/dev/null | awk '{print $2}' || true)"
  fi
  if [[ -z "$cols" || "$cols" == "0" ]]; then
    cols="$(tput cols 2>/dev/null || echo "${COLUMNS:-80}")"
  fi
  printf '%s' "${cols:-80}"
}

ui_intro() {
  # Gate decorative banner when stdout is not a TTY (unless FORCE_COLOR) or JSON mode
  if [[ "${JSON_OUTPUT:-false}" == "true" ]]; then
    return 0
  fi
  if [[ ! -t 1 && -z "${FORCE_COLOR:-}" ]]; then
    return 0
  fi

  local eyebrow=$1
  local heading=$2
  local description=${3:-}
  local meta=${4:-}

  local top rail cols
  top="${A_RAIL}┌  ${A_RESET}"
  rail="${A_RAIL}│${A_RESET}"
  cols="$(_term_cols)"

  local banner_full=(
    "░█▀▄░▀█▀░█▀▀░█▀▀░█▀▀░█▀▄░█▀▀░█▀█░█▀▀░█▀▀░░░█▀█░█▀▀░░░█▀█░█▀█░▀█▀░█▀█░▀█▀░█▀█░█▀█░█▀█░▀█▀░█▀▀░█▀▄"
    "░█░█░░█░░█▀▀░█▀▀░█▀▀░█▀▄░█▀▀░█░█░█░░░█▀▀░░░█░█░█▀▀░░░█░█░█▀▀░░█░░█░█░░█░░█░█░█░█░█▀█░░█░░█▀▀░█░█"
    "░▀▀░░▀▀▀░▀░░░▀░░░▀▀▀░▀░▀░▀▀▀░▀░▀░▀▀▀░▀▀▀░░░▀▀▀░▀░░░░░▀▀▀░▀░░░▀▀▀░▀░▀░▀▀▀░▀▀▀░▀░▀░▀░▀░░▀░░▀▀▀░▀▀░"
  )
  local banner_top=(
    "░█▀▄░▀█▀░█▀▀░█▀▀░█▀▀░█▀▄░█▀▀░█▀█░█▀▀░█▀▀░░░█▀█░█▀▀░"
    "░█░█░░█░░█▀▀░█▀▀░█▀▀░█▀▄░█▀▀░█░█░█░░░█▀▀░░░█░█░█▀▀░"
    "░▀▀░░▀▀▀░▀░░░▀░░░▀▀▀░▀░▀░▀▀▀░▀░▀░▀▀▀░▀▀▀░░░▀▀▀░▀░░░"
  )
  local banner_bot=(
    "░█▀█░█▀█░▀█▀░█▀█░▀█▀░█▀█░█▀█░█▀█░▀█▀░█▀▀░█▀▄"
    "░█░█░█▀▀░░█░░█░█░░█░░█░█░█░█░█▀█░░█░░█▀▀░█░█"
    "░▀▀▀░▀░░░▀▀▀░▀░▀░▀▀▀░▀▀▀░▀░▀░▀░▀░░▀░░▀▀▀░▀▀░"
  )
  echo
  printf '%s%s%s%s%s\n' "$top" "$A_BOLD" "$A_TEXT" "$eyebrow" "$A_RESET"
  _rail

  if (( cols >= 100 )); then
    _vp_gradient_lines "${rail}  " "${banner_full[@]}"
  elif (( cols >= 55 )); then
    _vp_gradient_lines "${rail}  " "${banner_top[@]}" "${banner_bot[@]}"
  else
    _vp_gradient_lines "${rail}  " "$heading"
  fi

  _rail
  if [[ -n "$description" ]]; then
    printf '%s  %s%s%s%s\n' "$rail" "$A_BOLD" "$A_TEXT" "$description" "$A_RESET"
  fi
  if [[ -n "$meta" ]]; then
    printf '%s  %s%s%s\n' "$rail" "$A_RAIL" "$meta" "$A_RESET"
  fi
  _rail
}

_format_duration_ms() {
  local ms=$1
  if (( ms < 1000 )); then
    printf '%dms' "$(( ms > 0 ? ms : 1 ))"
  elif (( ms < 10000 )); then
    printf '%d.%ds' "$(( ms / 1000 ))" "$(( (ms % 1000) / 100 ))"
  elif (( ms < 60000 )); then
    printf '%ds' "$(( (ms + 500) / 1000 ))"
  else
    local total_s=$(( (ms + 500) / 1000 ))
    printf '%dm %ds' "$(( total_s / 60 ))" "$(( total_s % 60 ))"
  fi
}

ui_outro() {
  local msg=$1
  local suffix=""
  if [[ -n "${START_NS:-}" ]]; then
    local now_ns elapsed_ms
    now_ns="$(date +%s%N)"
    elapsed_ms=$(( (now_ns - START_NS) / 1000000 ))
    suffix=" ${A_RAIL}($(_format_duration_ms "$elapsed_ms"))${A_RESET}"
  fi
  printf '%s└  %s%s%s%s%s%s\n\n' "$A_RAIL" "$A_RESET" "$A_BOLD" "$A_MINT" "$msg" "$A_RESET" "$suffix"
}

log_header() {
  printf '%s◆  %s%s%s%s%s\n' "$A_ACCENT" "$A_RESET" "$A_BOLD" "$A_TEXT" "$1" "$A_RESET"
}

log_info() {
  printf '%s│%s  %s%s%s\n' "$A_RAIL" "$A_RESET" "$A_SUB" "$1" "$A_RESET"
}

log_ok() {
  printf '%s│%s  %s✓%s %s%s%s\n' "$A_RAIL" "$A_RESET" "$A_MINT" "$A_RESET" "$A_TEXT" "$1" "$A_RESET"
}

log_warn() {
  printf '%s│%s  %s▲ %s%s\n' "$A_RAIL" "$A_RESET" "$A_WARN" "$1" "$A_RESET" >&2
}

log_err() {
  printf '%s│%s  %s✗ %s%s\n' "$A_RAIL" "$A_RESET" "$A_ERR" "$1" "$A_RESET" >&2
}

# Styled single-select picker (radio ● / ○, Enter to pick)
ui_select() {
  local header=$1
  local default_opt=$2
  shift 2

  python3 "$REPO_DIR/lib/picker.py" --single "$header" "$default_opt" "$@"
}

# Styled multi-select picker (Space/Tab/x to toggle, Clack/Nuxt rail)
ui_choose() {
  local header=$1
  local selected_csv=$2
  shift 2

  python3 "$REPO_DIR/lib/picker.py" "$header" "$selected_csv" "$@"
}

# Styled Clack-rail yes/no confirmation (stdlib Python, no gum dependency)
ui_confirm() {
  local prompt=$1
  python3 "$REPO_DIR/lib/tui.py" confirm "$prompt"
}

# Clack-rail spinner wrapper for slow commands (plain log in non-TTY / CI)
ui_spin() {
  local title=$1
  shift
  if [[ "$DRY_RUN" == "true" ]]; then
    printf '%s│%s    %sdry-run: %s%s\n' "$A_RAIL" "$A_RESET" "$A_RAIL" "$*" "$A_RESET"
    return 0
  fi
  python3 "$REPO_DIR/lib/tui.py" spin "$title" -- "$@"
}

# Run a command (or print it in --dry-run mode)
run_cmd() {
  if [[ "$DRY_RUN" == "true" ]]; then
    printf '%s│%s    %sdry-run: %s%s\n' "$A_RAIL" "$A_RESET" "$A_RAIL" "$*" "$A_RESET"
    return 0
  fi
  "$@"
}

# Cache rice.toml -> JSON once per session using Python stdlib tomllib (~15ms, no tomlq)
_ensure_cfg_json() {
  if [[ -z "${CONFIG_JSON:-}" ]]; then
    CONFIG_JSON="$(python3 -c 'import json, sys, tomllib
with open(sys.argv[1], "rb") as f:
    json.dump(tomllib.load(f), sys.stdout)' "$CONFIG_FILE")"
    export CONFIG_JSON
  fi
}

# Cache `pacman -Qq` once per session so modules & pickers don't rescan the package DB
_ensure_installed_pkgs() {
  if [[ -n "${INSTALLED_PKGS_FILE:-}" && -s "$INSTALLED_PKGS_FILE" ]]; then
    return 0
  fi
  if [[ -z "${INSTALLED_PKGS_FILE:-}" ]]; then
    INSTALLED_PKGS_FILE="$(mktemp --suffix=.pkgs)"
    export INSTALLED_PKGS_FILE
  fi
  pacman -Qq 2>/dev/null > "$INSTALLED_PKGS_FILE" || true
}

# Read a scalar value from rice.toml (returns empty string if null/missing)
cfg_get() {
  _ensure_cfg_json
  jq -r "$1 // empty" <<< "$CONFIG_JSON"
}

# Read a boolean value from rice.toml ("true" or "false")
cfg_bool() {
  _ensure_cfg_json
  jq -r "if ($1) == true then \"true\" else \"false\" end" <<< "$CONFIG_JSON"
}

# Read a TOML array into stdout, one item per line
cfg_list() {
  _ensure_cfg_json
  jq -r "($1 // [])[]" <<< "$CONFIG_JSON"
}

# Idempotently symlink src -> dest, backing up any existing non-matching file
link_config() {
  local src=$1
  local dest=$2

  if [[ ! -e "$src" ]]; then
    log_warn "Source missing, skipping: $src"
    return 0
  fi

  if [[ -L "$dest" && "$(readlink -f "$dest")" == "$(readlink -f "$src")" ]]; then
    log_ok "Already linked: $dest"
    return 0
  fi

  if [[ -e "$dest" || -L "$dest" ]]; then
    local backup="${dest}.bak.$(date +%s)"
    log_info "Backing up $dest -> $backup"
    run_cmd mv "$dest" "$backup"
  fi

  run_cmd mkdir -p "$(dirname "$dest")"
  run_cmd ln -s "$src" "$dest"
  log_ok "Linked $dest -> $src"
}

# Initialize an empty JSON execution plan
plan_init() {
  local file=$1
  jq -n '{
    clean: { pkgs: [], webapps: [], tuis: [], launchers: [] },
    apps: { install: [], aur: [], curated: [], scripts: [], plugins: [] },
    defaults: {},
    keybindings: [],
    dotfiles: [],
    dotfiles_tweaks: {},
    branding: { about: false, screensaver: false, limine: false, plymouth: false, greetd: false }
  }' > "$file"
}

# Atomically update $PLAN_FILE with a jq expression
plan_jq() {
  local tmp
  tmp="$(mktemp)"
  jq "$@" "$PLAN_FILE" > "$tmp" && mv "$tmp" "$PLAN_FILE"
}
