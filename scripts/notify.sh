#!/usr/bin/env bash
# notify.sh — Cross-platform desktop notifications for Savia
# Usage: ./scripts/notify.sh "Title" "Message" [--urgency low|normal|critical]
# Supports: Linux (notify-send), macOS (osascript), fallback (echo)
# Only the desktop channel is implemented. Exit 1 if the notice was not delivered.
# ─────────────────────────────────────────────────────────────────
set -uo pipefail
cat /dev/stdin > /dev/null 2>&1 || true

TITLE=""
MESSAGE=""
URGENCY="normal"
CHANNEL=""
CHANNEL_SET=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --urgency) URGENCY="$2"; shift 2 ;;
    --channel) CHANNEL="$2"; CHANNEL_SET=true; shift 2 ;;
    --message) MESSAGE="$2"; shift 2 ;;
    *)
      if [[ -z "$TITLE" ]]; then TITLE="$1"; else MESSAGE="$1"; fi
      shift ;;
  esac
done

TITLE="${TITLE:-Savia}"
[[ "$CHANNEL_SET" == "true" && -z "$CHANNEL" ]] && { echo "Error: --channel requires a non-empty value" >&2; exit 1; }
if [[ "$CHANNEL_SET" == "true" && -n "$CHANNEL" ]]; then
  case "$CHANNEL" in
    desktop) ;;
    slack|nctalk|whatsapp|email)
      echo "Error: el canal '$CHANNEL' no está implementado en este guion; no se ha enviado nada" >&2; exit 1 ;;
    *)echo "Error: unknown channel type '$CHANNEL'. Valid: desktop, slack, nctalk, whatsapp, email" >&2; exit 1 ;;
  esac
fi
[ -z "$MESSAGE" ] && { echo "Usage: $0 \"Title\" \"Message\" [--urgency low|normal|critical] [--channel TYPE --message TEXT]" >&2; exit 1; }

terminal_notice() { printf '\a'; echo "[$TITLE] $MESSAGE"; }
not_delivered() {  # not_delivered <herramienta>: respaldo de terminal, sin dar por entregado
  terminal_notice
  echo "Error: $1 falló; aviso NO entregado al escritorio, solo mostrado en la terminal" >&2
  exit 1
}

# ── Linux (notify-send) ──
if command -v notify-send >/dev/null 2>&1; then
  notify-send -u "$URGENCY" -- "$TITLE" "$MESSAGE" 2>/dev/null || not_delivered notify-send
  exit 0
fi

# ── macOS (osascript) ── el texto va como argumento, nunca dentro del programa
if command -v osascript >/dev/null 2>&1; then
  osascript -e 'on run argv' \
    -e 'display notification (item 1 of argv) with title (item 2 of argv)' \
    -e 'end run' -- "$MESSAGE" "$TITLE" 2>/dev/null || not_delivered osascript
  exit 0
fi

# ── Fallback: terminal bell + echo ──
terminal_notice
