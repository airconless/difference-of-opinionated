#!/usr/bin/env bash
# Module 15: Interactive recommended apps installer (--plan collects choices, --apply installs).

set -euo pipefail
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"

MODE="${1:-both}"

do_plan() {
  log_header "Install apps"

  _ensure_cfg_json

  # Use session-cached pacman -Qq snapshot
  _ensure_installed_pkgs
  declare -A installed_pkgs=()
  local p
  while IFS= read -r p; do
    [[ -n "$p" ]] && installed_pkgs[$p]=1
  done < "$INSTALLED_PKGS_FILE"

  is_installed() {
    local check=$1
    case "$check" in
      pkg:*)
        [[ -n "${installed_pkgs[${check#pkg:}]:-}" ]]
        ;;
      cmd:*)
        command -v "${check#cmd:}" >/dev/null 2>&1
        ;;
      desktop:*)
        local f="${check#desktop:}"
        [[ -f "$HOME/.local/share/applications/$f" || -f "/usr/share/applications/$f" ]]
        ;;
      plugin:*)
        [[ -d "$HOME/.config/omarchy/plugins/${check#plugin:}" ]]
        ;;
      *)
        return 1
        ;;
    esac
  }

  local options=() preselected=() already_installed=()
  declare -A item_method=() item_target=()

  local name desc method target check is_def badge label
  while IFS=$'\t' read -r name desc method target check is_def; do
    [[ -n "$name" ]] || continue
    case "$method" in
      curated) badge="[omarchy]" ;;
      aur)     badge="[aur]    " ;;
      script)  badge="[script] " ;;
      plugin)  badge="[plugin] " ;;
      *)       badge="[pkg]    " ;;
    esac
    label="$badge $name"
    item_method[$label]="$method"
    item_target[$label]="$target"

    if is_installed "$check"; then
      already_installed+=("!disabled!${label}::${desc:+$desc · }already installed")
    else
      options+=("${label}${desc:+::$desc}")
      if [[ "$is_def" == "true" ]]; then
        preselected+=("$label")
      fi
    fi
  done < <(
    jq -r '(.apps.catalog // [])[] | [
      (.name // ""),
      (.desc // ""),
      (.method // "repo"),
      (.target // ""),
      (.check // ("pkg:" + (.target // ""))),
      (if .default == true then "true" else "false" end)
    ] | @tsv' <<< "$CONFIG_JSON"
  )

  local available_count=${#options[@]}
  if (( available_count == 0 && ${#already_installed[@]} == 0 )); then
    log_info "No apps configured in [[apps.catalog]]"
    return 0
  fi

  if (( ${#already_installed[@]} > 0 )); then
    options+=("!heading!Already installed" "${already_installed[@]}")
  fi

  local chosen=()
  if [[ "${AUTO_PLAN:-false}" == "true" ]]; then
    log_info "Auto-queuing ${#preselected[@]} recommended app(s)"
    chosen=("${preselected[@]}")
  elif [[ "$DRY_RUN" == "true" && ! -t 0 ]]; then
    log_info "dry-run: found $available_count available, ${#already_installed[@]} already installed; ${#preselected[@]} preselected"
    chosen=("${preselected[@]}")
  elif [[ ! -t 0 ]]; then
    chosen=("${preselected[@]}")
  else
    local selected_csv=""
    if (( ${#preselected[@]} > 0 )); then
      selected_csv="$(IFS=,; echo "${preselected[*]}")"
    fi
    local picker_out="" picker_rc=0
    picker_out="$(ui_choose "Select apps to INSTALL" "$selected_csv" "${options[@]}")" || picker_rc=$?
    (( picker_rc == 130 )) && exit 130
    chosen=()
    if [[ -n "$picker_out" ]]; then
      mapfile -t chosen <<< "$picker_out"
    fi
  fi

  if (( ${#chosen[@]} == 0 )); then
    log_info "Nothing queued for installation"
    return 0
  fi

  local batch_tsv="" item m t clean_name
  for item in "${chosen[@]}"; do
    m="${item_method[$item]:-}"
    t="${item_target[$item]:-}"
    [[ -n "$t" ]] || continue
    clean_name="${item#*] }"
    clean_name="${clean_name#"${clean_name%%[![:space:]]*}"}"
    batch_tsv+="${m}"$'\t'"${clean_name}"$'\t'"${t}"$'\n'
  done

  if [[ -n "$batch_tsv" ]]; then
    local patch_json
    patch_json="$(printf '%s' "$batch_tsv" | jq -Rs '
      split("\n") | map(select(length > 0) | split("\t")) |
      reduce .[] as $row (
        {install: [], aur: [], curated: [], scripts: [], plugins: []};
        if $row[0] == "repo" then .install += [$row[2]]
        elif $row[0] == "aur" then .aur += [$row[2]]
        elif $row[0] == "curated" then .curated += [$row[2]]
        elif $row[0] == "script" then .scripts += [{name: $row[1], cmd: $row[2]}]
        elif $row[0] == "plugin" then .plugins += [{name: $row[1], url: $row[2]}]
        else .
        end
      )
    ')"
    plan_jq --argjson p "$patch_json" '
      .apps.install += $p.install
      | .apps.aur += $p.aur
      | .apps.curated += $p.curated
      | .apps.scripts += $p.scripts
      | .apps.plugins += $p.plugins
    '
  fi
  log_info "Queued ${#chosen[@]} app(s) for installation"
}

do_apply() {
  mapfile -t to_install < <(jq -r '.apps.install[]' "$PLAN_FILE")
  mapfile -t to_aur < <(jq -r '.apps.aur[]' "$PLAN_FILE")
  mapfile -t curated < <(jq -r '.apps.curated[]' "$PLAN_FILE")
  local script_count plugin_count
  script_count="$(jq -r '.apps.scripts | length' "$PLAN_FILE")"
  plugin_count="$(jq -r '.apps.plugins | length' "$PLAN_FILE")"

  if (( ${#to_install[@]} + ${#to_aur[@]} + ${#curated[@]} + script_count + plugin_count == 0 )); then
    return 0
  fi

  log_header "Install apps"

  if (( ${#to_install[@]} > 0 )); then
    log_info "Installing repo packages: ${to_install[*]}"
    run_cmd omarchy pkg add "${to_install[@]}"
  fi

  if (( ${#to_aur[@]} > 0 )); then
    log_info "Installing AUR packages: ${to_aur[*]}"
    run_cmd omarchy pkg aur add "${to_aur[@]}"
  fi

  local entry
  for entry in "${curated[@]}"; do
    log_info "Running curated installer: omarchy install $entry"
    # shellcheck disable=SC2086
    run_cmd omarchy install $entry
  done

  local s_name s_cmd
  while IFS=$'\t' read -r s_name s_cmd; do
    [[ -n "$s_cmd" ]] || continue
    log_info "Installing $s_name..."
    run_cmd bash -c "$s_cmd"
  done < <(jq -r '.apps.scripts[] | "\(.name)\t\(.cmd)"' "$PLAN_FILE")

  local p_name p_url
  while IFS=$'\t' read -r p_name p_url; do
    [[ -n "$p_url" ]] || continue
    log_info "Installing Omarchy plugin: $p_name"
    run_cmd omarchy plugin add "$p_url" --enable --yes
  done < <(jq -r '.apps.plugins[] | "\(.name)\t\(.url)"' "$PLAN_FILE")

  log_ok "Install module finished"
}

case "$MODE" in
  --plan)  do_plan ;;
  --apply) do_apply ;;
  both)    do_plan; do_apply ;;
  *) echo "Unknown mode: $MODE" >&2; exit 1 ;;
esac
