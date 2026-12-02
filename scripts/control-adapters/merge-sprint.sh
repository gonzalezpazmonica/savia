#!/usr/bin/env bash
# scripts/control-adapters/merge-sprint.sh — adaptador del merge-sprint (S1) para el plano
# de control de SE-498 (R4). Lo invoca `savia-control.py` según `executors.json`:
#
#   merge-sprint.sh halt <epoch> <mode> <reason>   pause/quarantine → `merge-sprint.sh stop`
#                                                  revoke           → `stop` + `revoke` (mueve el grant)
#   merge-sprint.sh resume <epoch>                 no levanta nada: el STOP de S1 solo lo levanta
#                                                  un grant nuevo de la operadora (pending_manual)
#   merge-sprint.sh status                         STOP presente → STOPPED; ausente → RUNNING
#
# No reimplementa el STOP del sprint: llama a sus propias órdenes. Si fallan, sale 1 sin
# acuse (el plano lo registra como SIN_ACUSE). `reason` es opaco y no se pasa a nadie.
# Salida: una línea JSON en stdout y exit 0; uso incorrecto, exit 2.
set -uo pipefail

ADP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MS="$ADP_DIR/../merge-sprint.sh"
HOME_MS="${MERGE_SPRINT_HOME:-$HOME/.savia/merge-sprint}"   # el mismo que resuelve merge-sprint.sh
PENDING="merge-sprint.sh grant <digest del manifiesto>, emitido por la operadora en la época vigente"

ack() {  # ack <estado> [pending_manual]
  if [[ $# -ge 2 ]]; then
    printf '{"native_state":"%s","pending_manual":"%s"}\n' "$1" "$2"
  else
    printf '{"native_state":"%s","pending_manual":null}\n' "$1"
  fi
}

native() { if [[ -e "$HOME_MS/STOP" ]]; then echo STOPPED; else echo RUNNING; fi; }

case "${1:-}" in
  halt)
    [[ $# -eq 4 && "$2" =~ ^[0-9]{1,9}$ ]] || exit 2
    case "$3" in PAUSED|QUARANTINED|REVOKED) ;; *) exit 2 ;; esac
    bash "$MS" stop >/dev/null 2>&1 || { echo "merge-sprint.sh stop falló" >&2; exit 1; }
    if [[ "$3" == REVOKED ]]; then
      bash "$MS" revoke >/dev/null 2>&1 || { echo "merge-sprint.sh revoke falló" >&2; exit 1; }
      if [[ -e "$HOME_MS/grant.json" ]]; then echo "el grant sigue en su sitio tras revoke" >&2; exit 1; fi
    fi
    [[ "$(native)" == STOPPED ]] || { echo "STOP del sprint ausente tras stop" >&2; exit 1; }
    ack STOPPED
    ;;
  resume)
    [[ $# -eq 2 && "$2" =~ ^[0-9]{1,9}$ ]] || exit 2
    if [[ "$(native)" == STOPPED ]]; then ack STOPPED "$PENDING"; else ack RUNNING; fi
    ;;
  status)
    [[ $# -eq 1 ]] || exit 2
    if [[ "$(native)" == STOPPED ]]; then ack STOPPED "$PENDING"; else ack RUNNING; fi
    ;;
  *)
    echo "uso: merge-sprint.sh halt <epoch> <mode> <reason> | resume <epoch> | status" >&2
    exit 2
    ;;
esac
