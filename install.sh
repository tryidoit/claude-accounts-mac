#!/bin/bash
# Copies the scripts into ~/ClaudeAccounts and builds the menu bar app + Raycast commands.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEST="${CLAUDE_ACCTS_ROOT:-$HOME/ClaudeAccounts}"
mkdir -p "$DEST"
if [ "$HERE" != "$DEST" ]; then cp "$HERE/claude-accounts.sh" "$HERE/ClaudeMenu.swift" "$HERE/UsageMonitor.swift" "$DEST/"; fi
chmod +x "$DEST/claude-accounts.sh"
exec "$DEST/claude-accounts.sh" install
