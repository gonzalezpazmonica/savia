#!/usr/bin/env bash
# savia-bootstrap-log.sh — SPEC-CONSOLIDACION R3: log de instalación/arranque.
#
# Registra cada paso del bootstrap (instalador, hooks, sesión) en un log
# append-only injestable por el propio arranque para auto-corrección.
#
#   output/install-logs/YYYYMMDD-install.tsv   — append por día (paso, exit, ts, msg)
#   .savia/install.log                          — last 200 líneas (rotativo)
#
# Nunca rompe el arranque: exit 0 siempre (RN-02).
#
# Usage:
#   savia-bootstrap-log.sh write <step> <exit_code> [message]
#   savia-bootstrap-log.sh recent [N]
# Exit: 0 siempre
set -uo pipefail

ROOT="${PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LOG_DIR="$ROOT/output/install-logs"
ROTATE_LOG="${SAVIA_INSTALL_LOG:-$HOME/.savia/install.log}"
ACTION="${1:-recent}"
STEP="${2:-}"
CODE="${3:-0}"
MSG="${4:-}"

# shellcheck source=lib/value-redact.sh
source "$ROOT/scripts/lib/value-redact.sh" 2>/dev/null \
  || source "$(dirname "${BASH_SOURCE[0]}")/lib/value-redact.sh"

# Aud4: nunca seguir symlinks (destino, directorio ni temporal).
unsafe_path() { [[ -L "$1" ]]; }

iso_ts() { date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || echo "?"; }

# append_safe <file> <line>: 0 si escribió; 1 si rechazó o falló.
append_safe() {
  local f="$1" line="$2"
  unsafe_path "$f" && return 1
  [[ -d "$f" ]] && return 1
  printf '%s\n' "$line" >> "$f" 2>/dev/null
}

case "$ACTION" in
  write)
    if [[ -z "$STEP" ]]; then
      echo "usage: savia-bootstrap-log.sh write <step> <exit_code> [message]" >&2
      exit 0
    fi
    MSG="$(redact_values "$MSG")"
    degraded=0
    if unsafe_path "$ROOT/output" || unsafe_path "$LOG_DIR"; then
      degraded=1
    else
      mkdir -p "$LOG_DIR" 2>/dev/null || true
    fi
    line="$(printf '%s\t%s\t%s\t%s' "$(iso_ts)" "$STEP" "$CODE" "$MSG")"
    day_file="$LOG_DIR/$(date -u +%Y%m%d)-install.tsv"
    if [[ $degraded -eq 0 ]]; then
      append_safe "$day_file" "$line" || degraded=1
    fi
    mkdir -p "$(dirname "$ROTATE_LOG")" 2>/dev/null || true
    if append_safe "$ROTATE_LOG" "$line"; then
      # Rotar a 200 líneas (mantener cola) sin seguir symlinks
      if ! unsafe_path "$ROTATE_LOG.tmp"; then
        tail -n 200 "$ROTATE_LOG" > "$ROTATE_LOG.tmp" 2>/dev/null \
          && mv "$ROTATE_LOG.tmp" "$ROTATE_LOG" 2>/dev/null || true
      fi
    else
      degraded=1
    fi
    if [[ $degraded -eq 1 ]]; then
      echo "log degradado: $STEP exit=$CODE no se registró por completo (symlink o fallo de escritura)"
    else
      echo "logged: $STEP exit=$CODE → $day_file"
    fi
    ;;
  recent)
    N="${2:-20}"
    echo "── Recent install log (last $N) ──"
    tail -n "$N" "$ROTATE_LOG" 2>/dev/null || echo "(no log yet)"
    ;;
  *)
    echo "usage: savia-bootstrap-log.sh {write|recent} [args]" >&2
    exit 0
    ;;
esac
exit 0