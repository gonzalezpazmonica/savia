#!/usr/bin/env bash
set -uo pipefail
# action-review.sh — SE-445 S3: revisor de acciones opt-in sobre Bash (PreToolUse).
#
# Doble opt-in (SPEC-186): SAVIA_ACTION_REVIEW=on Y SAVIA_ACTION_REVIEW_CONFIRMED=1 (lo exporta el
# lanzador autonomo solo con --confirm-autonomous). Sin ambas sale con 0 sin hacer nada.
# Logica, reglas y fail-closed en tiers 3/4: scripts/action-review.py y
# docs/rules/domain/action-review-policy.md. Exit 2 = bloqueo. Sin stdout al permitir.
# Uso: action-review.sh [--dry-run]  (payload JSON por stdin)

DRY=0
[[ "${1:-}" == "--dry-run" ]] && DRY=1

if [[ $DRY -eq 0 ]]; then
  case "${SAVIA_ACTION_REVIEW:-off}" in on|true|1) ;; *) exit 0 ;; esac
  [[ "${SAVIA_ACTION_REVIEW_CONFIRMED:-}" == "1" ]] || exit 0
fi

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
REVIEWER="$PROJECT_DIR/scripts/action-review.py"

# Sin revisor que decida: fail-closed en tier 3/4, igual que sin python3 (antes salía 0).
fail_closed() {
  case "${SAVIA_RISK_TIER:-3}" in 1|2) exit 0 ;; *) echo "[action-review] $1; fail-closed." >&2; exit 2 ;; esac
}
[[ -f "$REVIEWER" ]] || fail_closed "falta $REVIEWER"

# python3 de un directorio del sistema no escribible: uno plantado delante en PATH
# decidiría por el revisor. Solo se fija el intérprete; el PATH del revisor no cambia (lanza el CLI).
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/safe-env.sh" 2>/dev/null || { echo "[action-review] falta lib/safe-env.sh; fail-closed." >&2; exit 2; }
PY=$(savia_trusted_bin python3) || fail_closed "python3 no disponible"  # en los directorios de confianza
unset PYTHONPATH PYTHONHOME PYTHONSTARTUP
exec "$PY" "$REVIEWER" "$@"
