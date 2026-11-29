#!/usr/bin/env bash
# scripts/control-adapters/overnight-loop.sh — adaptador del bucle nocturno (S4) para el
# plano de control de SE-498 (R4). Lo invoca `savia-control.py` según `executors.json`:
#
#   overnight-loop.sh halt <epoch> <mode> <reason>   → acuse STOPPED
#   overnight-loop.sh resume <epoch>                 → acuse RUNNING
#   overnight-loop.sh status                         → estado nativo derivado
#
# El bucle consulta `savia-control.py check --executor overnight-loop` antes de lanzar
# cada tarea, así que no hay STOP nativo que levantar: en `pause` la tarea en curso
# termina y no se lanza la siguiente; en `revoke` además se mata la tarea en curso.
# `reason` es opaco (tercer posicional): no se interpreta ni se imprime.
# Salida: una línea JSON en stdout y exit 0; uso incorrecto, exit 2.
set -uo pipefail

ADP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTROL="$ADP_DIR/../savia-control.py"
RUN_DIR="${HOME}/.savia/run/overnight-loop"   # un fichero <pid-del-bucle>.pid con el PID de su timeout(1)
EXECUTOR="overnight-loop"

ack() { printf '{"native_state":"%s","pending_manual":null}\n' "$1"; }

# PID vivo cuyo programa es timeout(1): nunca se mata un PID reutilizado por otro proceso.
_is_task_timeout() {
  local pid="$1" comm
  [[ "$pid" =~ ^[1-9][0-9]{0,9}$ ]] || return 1
  comm="$(ps -p "$pid" -o comm= 2>/dev/null)" || return 1
  comm="${comm##*/}"
  [[ "$comm" == timeout || "$comm" == gtimeout ]]
}

# Imprime los PID de las tareas en curso de todos los bucles de esta persona.
_live_tasks() {
  local f pid
  [[ -d "$RUN_DIR" ]] || return 0
  for f in "$RUN_DIR"/*.pid; do
    [[ -f "$f" ]] || continue
    pid="$(head -c 32 "$f" 2>/dev/null | tr -cd '0-9')"
    if _is_task_timeout "$pid"; then printf '%s\n' "$pid"; fi
  done
}

case "${1:-}" in
  halt)
    [[ $# -eq 4 ]] || exit 2
    if [[ "$2" =~ ^[0-9]{1,9}$ && "$3" == REVOKED ]]; then
      # timeout(1) reenvía TERM a la tarea que vigila.
      while read -r pid; do
        [[ -n "$pid" ]] && kill -TERM "$pid" 2>/dev/null
      done < <(_live_tasks)
    fi
    ack STOPPED
    ;;
  resume)
    [[ $# -eq 2 ]] || exit 2
    ack RUNNING
    ;;
  status)
    [[ $# -eq 1 ]] || exit 2
    # Modo según el plano; sin python3 o con error del plano, parado (fail-closed).
    rc=0; out=""
    if command -v python3 >/dev/null 2>&1; then
      out="$(python3 -I "$CONTROL" check --executor "$EXECUTOR" 2>&1)" || rc=$?
    else
      rc=127
    fi
    if [[ "$rc" -eq 0 ]]; then
      ack RUNNING
    elif [[ "$rc" -eq 6 && "$out" == "REVOKED por "* && -n "$(_live_tasks)" ]]; then
      # El modo es la primera palabra de `check`; el motivo (texto libre) nunca decide.
      # Revocado con una tarea aún viva: no ha parado de verdad (status lo verá como discrepancia).
      ack RUNNING
    else
      ack STOPPED
    fi
    ;;
  *)
    echo "uso: overnight-loop.sh halt <epoch> <mode> <reason> | resume <epoch> | status" >&2
    exit 2
    ;;
esac
