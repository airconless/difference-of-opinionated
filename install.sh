#!/usr/bin/env bash
# Difference of Opinionated — one-liner installer
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/airconless/difference-of-opinionated/main/install.sh | bash
#   opinionate

set -euo pipefail

REPO_URL="${DOO_REPO_URL:-https://github.com/airconless/difference-of-opinionated.git}"
INSTALL_DIR="${DOO_DIR:-$HOME/.local/share/difference-of-opinionated}"
BIN_DIR="${DOO_BIN_DIR:-$HOME/.local/bin}"

if ! command -v git >/dev/null 2>&1; then
  echo "error: git is required" >&2
  exit 1
fi

if [[ -d "$INSTALL_DIR/.git" ]]; then
  echo "Updating Difference of Opinionated in $INSTALL_DIR..."
  git -C "$INSTALL_DIR" pull --ff-only
elif [[ -e "$INSTALL_DIR" ]]; then
  echo "error: $INSTALL_DIR already exists and is not a git repo" >&2
  exit 1
else
  echo "Cloning Difference of Opinionated into $INSTALL_DIR..."
  mkdir -p "$(dirname "$INSTALL_DIR")"
  git clone --depth 1 "$REPO_URL" "$INSTALL_DIR"
fi

mkdir -p "$BIN_DIR"
ln -sfn "$INSTALL_DIR/setup.sh" "$BIN_DIR/opinionate"

if [[ $# -gt 0 ]]; then
  if [[ -e /dev/tty ]]; then
    exec "$BIN_DIR/opinionate" "$@" </dev/tty
  else
    exec "$BIN_DIR/opinionate" "$@"
  fi
fi

echo ""
echo "Installed 'opinionate' -> $BIN_DIR/opinionate"
if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
  echo "Note: add $BIN_DIR to your PATH (e.g. export PATH=\"$BIN_DIR:\$PATH\")"
fi
echo "Run 'opinionate' to launch."
