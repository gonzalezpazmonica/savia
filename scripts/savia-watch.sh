#!/usr/bin/env bash
# savia-watch.sh — Live activity feed from Savia
# Usage: bash scripts/savia-watch.sh [--compact]

LOG="$HOME/.savia/live.log"
mkdir -p "$HOME/.savia"
if [[ -L "$LOG" || -L "$HOME/.savia" ]]; then
  echo "ERROR: $LOG es un symlink; se rechaza" >&2
  exit 1
fi
touch "$LOG" || { echo "ERROR: no se pudo preparar $LOG" >&2; exit 1; }

echo "━━ Savia Watch — actividad en tiempo real ━━"
echo "   Log: $LOG"
echo "   Ctrl+C para salir"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

if [[ "${1:-}" == "--compact" ]]; then
  tail -f "$LOG" | grep --line-buffered -E "^.*(▶|✓|⚠|❌|━|⚙|✏|📝|🤖|⚡)"
else
  tail -f "$LOG"
fi
