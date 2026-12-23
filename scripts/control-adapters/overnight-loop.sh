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
RUN_DIR="${HOME}/.savia/run/overnight-loop"   # un fichero <pid-del-bucle>.pid con el PID de su timeout(1) y su arranque
EXECUTOR="overnight-loop"

ack() { printf '{"native_state":"%s","pending_manual":null}\n' "$1"; }

# Hora de arranque de un PID (formato fijo, independiente del idioma); vacía si no existe.
_start_time() { LC_ALL=C ps -p "$1" -o lstart= 2>/dev/null | sed 's/^ *//;s/ *$//'; }

# PID vivo cuyo programa es timeout(1) y que arrancó cuando dice el fichero: nunca se mata
# un PID reutilizado por otro proceso, aunque también sea un timeout.
_is_task_timeout() {
  local pid="$1" started="$2" comm now
  [[ "$pid" =~ ^[1-9][0-9]{0,9}$ && -n "$started" ]] || return 1
  comm="$(ps -p "$pid" -o comm= 2>/dev/null)" || return 1
  comm="${comm##*/}"
  [[ "$comm" == timeout || "$comm" == gtimeout ]] || return 1
  now="$(_start_time "$pid")"
  [[ -n "$now" && "$now" == "$started" ]]
}

# Rellena LIVE (PID de las tareas en curso de todos los bucles de esta persona) y BAD (1 si el
# inventario no se pudo leer o un registro no se pudo validar: nunca se asume «no hay tareas»).
# Cada fichero: «<pid> <hora de arranque según ps -o lstart>» en una línea.
# Se llama en el shell principal (no en subshell) para conservar LIVE y BAD.
LIVE=(); BAD=0
_scan_tasks() {
  local f line pid started
  LIVE=(); BAD=0
  [[ -e "$RUN_DIR" ]] || return 0
  [[ -d "$RUN_DIR" && -r "$RUN_DIR" ]] || { BAD=1; return 0; }
  for f in "$RUN_DIR"/*.pid; do
    [[ -e "$f" ]] || continue
    line="$(head -c 128 "$f" 2>/dev/null | head -1 | tr -cd '[:print:]')"
    pid="${line%% *}"
    started="${line#"$pid"}"; started="${started# }"
    if [[ ! "$pid" =~ ^[1-9][0-9]{0,9}$ || -z "$started" ]]; then BAD=1; continue; fi
    if _is_task_timeout "$pid" "$started"; then LIVE+=("$pid"); fi
  done
}

ack_incomplete() {  # el efecto puede seguir vivo: no se acusa STOPPED
  # Congelado en lint-dato-en-filtro: $1 solo es texto fijo de este fichero y PID ya
  # validados con ^[1-9][0-9]{0,9}$; jq puede faltar y este acuse tiene que salir igual.
  printf '{"native_state":"RUNNING","pending_manual":"%s"}\n' "$1"
}

case "${1:-}" in
  halt)
    [[ $# -eq 4 ]] || exit 2
    if [[ "$2" =~ ^[0-9]{1,9}$ && "$3" == REVOKED ]]; then
      _scan_tasks
      # timeout(1) reenvía TERM a la tarea que vigila.
      for pid in "${LIVE[@]}"; do kill -TERM "$pid" 2>/dev/null; done
      # Esperar a que terminen de verdad (hasta ~5 s) y volver a mirar.
      for _ in $(seq 1 50); do
        _scan_tasks
        [[ "${#LIVE[@]}" -eq 0 ]] && break
        sleep 0.1
      done
      if [[ "$BAD" -ne 0 ]]; then
        ack_incomplete "inventario de tareas ilegible: comprobar a mano que el bucle nocturno no tiene tareas vivas"
        exit 0
      fi
      if [[ "${#LIVE[@]}" -ne 0 ]]; then
        ack_incomplete "la tarea ${LIVE[*]} sigue viva tras TERM: matarla a mano"
        exit 0
      fi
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
    elif _scan_tasks; [[ "$rc" -eq 6 && "$out" == "REVOKED por "* && ( "${#LIVE[@]}" -gt 0 || "$BAD" -ne 0 ) ]]; then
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
