#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$ROOT/scripts/build-app.sh"

mkdir -p "$HOME/.local/bin"
echo "Installing /Applications/AGY Pulse.app ..."
rm -rf "/Applications/AGY Pulse.app"
ditto "$ROOT/build/AGY Pulse.app" "/Applications/AGY Pulse.app"

echo "Installing ~/.local/bin/agy-pulse ..."
cp -f "$ROOT/build/agy-pulse" "$HOME/.local/bin/agy-pulse"
chmod 755 "$HOME/.local/bin/agy-pulse"

echo "Installed successfully:"
echo "  App : /Applications/AGY Pulse.app"
echo "  CLI : $HOME/.local/bin/agy-pulse"
