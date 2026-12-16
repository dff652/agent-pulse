#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$ROOT/scripts/build-app.sh"

mkdir -p "$HOME/.local/bin"
echo "Installing /Applications/AgentPulse.app ..."
rm -rf "/Applications/AgentPulse.app"
ditto "$ROOT/build/AgentPulse.app" "/Applications/AgentPulse.app"

echo "Installing ~/.local/bin/agent-pulse ..."
cp -f "$ROOT/build/agent-pulse" "$HOME/.local/bin/agent-pulse"
chmod 755 "$HOME/.local/bin/agent-pulse"

# Clean up legacy AGY Pulse artifacts if present
if [ -d "/Applications/AGY Pulse.app" ]; then
  echo "Removing legacy /Applications/AGY Pulse.app ..."
  rm -rf "/Applications/AGY Pulse.app"
fi
if [ -f "$HOME/.local/bin/agy-pulse" ]; then
  echo "Removing legacy ~/.local/bin/agy-pulse ..."
  rm -f "$HOME/.local/bin/agy-pulse"
fi

echo "Installed successfully:"
echo "  App : /Applications/AgentPulse.app"
echo "  CLI : $HOME/.local/bin/agent-pulse"
