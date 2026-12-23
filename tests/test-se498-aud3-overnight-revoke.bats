#!/usr/bin/env bats
# SE-498 — auditoría externa 2026-12-14, P1 nº 1 y nº 4 (bucle nocturno y su adaptador).
#
# nº 1: una revocación completada durante el checkpoint previo al lanzamiento dejaba
#       que la tarea se ejecutase igualmente (la comprobación posterior llegaba tarde).
# nº 4: el adaptador acusaba STOPPED sin comprobar que la tarea hubiera parado, y el
#       bucle lanzaba aunque no pudiera registrar el PID de la tarea.

load fixtures/savia-control/setup

setup() {
  setup_control
  export OVERNIGHT_COHERENCE_GATE=off
  for f in overnight-sprint-loop.sh overnight-sprint-state.sh recursion-guard-export.sh savia-double-optin-check.sh; do
    cp "$SRC_ROOT/scripts/$f" "$R/scripts/"
  done
  mkdir -p "$R/scripts/control-adapters"
  cp "$SRC_ROOT/scripts/control-adapters/overnight-loop.sh" "$R/scripts/control-adapters/"
  LOOP="$R/scripts/overnight-sprint-loop.sh"
  ADP="$R/scripts/control-adapters/overnight-loop.sh"
  WS="$T/ws"
  # Puertas del bucle (opt-in SPEC-186 y rama agent/*) satisfechas: aquí se prueba la revocación.
  git init -q -b agent/x "$WS"
  export OVERNIGHT_SPRINT_ENABLED=true
  mkdir -p "$SAVIA_CONTROL_DIR"
  printf '{"overnight-loop":{"adapter":"%s"}}' "$ADP" > "$SAVIA_CONTROL_DIR/executors.json"
}

_tasks() {
  python3 -I -c 'import json,sys; json.dump([{"id":1,"description":"uno","status":"pending"},{"id":2,"description":"dos","status":"pending"}], open(sys.argv[1],"w"))' "$T/tasks-$1.json"
}

@test "P1-1: revoke durante el checkpoint previo al lanzamiento: la tarea no ejecuta nada" {
  _tasks r1
  {
    echo '#!/usr/bin/env bash'
    echo "if [[ \"\$1\" == checkpoint && ! -e \"$T/revoked-r1\" ]]; then"
    echo "  : > \"$T/revoked-r1\""
    echo "  python3 -I \"$R/scripts/savia-control.py\" revoke --reason durante-checkpoint >/dev/null 2>&1"
    echo "fi"
    echo "exec bash \"$R/scripts/overnight-sprint-state.sh\" \"\$@\""
  } > "$T/state-wrap.sh"
  chmod +x "$T/state-wrap.sh"
  {
    echo "source \"$LOOP\""
    echo "STATE_SCRIPT=\"$T/state-wrap.sh\""
    echo "run_agent_task() { echo ran > \"$T/ran-r1\"; return 0; }"
    echo "CONFIRM_AUTONOMOUS=1; SPRINT_ID=r1; TASKS_FILE=\"$T/tasks-r1.json\"; MAX_TASKS=2"
    echo "run_loop"
  } > "$T/caller.sh"
  run env SAVIA_WORKSPACE_DIR="$WS" bash "$T/caller.sh"
  echo "$output"
  [ -e "$T/revoked-r1" ]
  [ ! -e "$T/ran-r1" ]
  run grep -c "TASK_DONE" "$WS/output/agent-runs/r1-audit.log"
  [ "$output" = "0" ]
  grep -q "LOOP_STOP reason=control_halted" "$WS/output/agent-runs/r1-audit.log"
}

@test "P1-4: si no se puede registrar el PID de la tarea, no se lanza (fail-closed)" {
  _tasks r4
  mkdir -p "$HOME/.savia"; : > "$HOME/.savia/run"    # el directorio de registro no se puede crear
  {
    echo "source \"$LOOP\""
    echo "run_agent_task() { echo ran > \"$T/ran-r4\"; return 0; }"
    echo "CONFIRM_AUTONOMOUS=1; SPRINT_ID=r4; TASKS_FILE=\"$T/tasks-r4.json\"; MAX_TASKS=1"
    echo "run_loop"
  } > "$T/caller.sh"
  run env SAVIA_WORKSPACE_DIR="$WS" bash "$T/caller.sh"
  echo "$output"
  [ ! -e "$T/ran-r4" ]
  run grep -c "TASK_DONE" "$WS/output/agent-runs/r4-audit.log"
  [ "$output" = "0" ]
  grep -q "LOOP_STOP" "$WS/output/agent-runs/r4-audit.log"
}

@test "P1-4: halt REVOKED con inventario ilegible no acusa STOPPED" {
  mkdir -p "$HOME/.savia/run"; : > "$HOME/.savia/run/overnight-loop"   # RUN_DIR es un fichero
  run bash "$ADP" halt 1 REVOKED "x"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"native_state":"RUNNING"'* ]]
  [[ "$output" == *'"pending_manual":"'* ]]
}

@test "P1-4: halt REVOKED con tarea viva que ignora TERM no acusa STOPPED" {
  mkdir -p "$HOME/.savia/run/overnight-loop"
  timeout 60 bash -c 'trap "" TERM; while :; do sleep 1; done' >/dev/null 2>&1 3>&- &
  tp=$!
  sleep 0.5
  st="$(LC_ALL=C ps -p "$tp" -o lstart= | sed 's/^ *//;s/ *$//')"
  printf '%s %s\n' "$tp" "$st" > "$HOME/.savia/run/overnight-loop/9999.pid"
  run bash "$ADP" halt 1 REVOKED "x"
  pkill -KILL -P "$tp" 2>/dev/null || true   # primero el hijo que ignora TERM, luego timeout(1)
  kill -KILL "$tp" 2>/dev/null || true
  echo "$output"
  [[ "$output" == *'"native_state":"RUNNING"'* ]]
}

@test "P1-4 negativo: halt REVOKED sin tareas vivas acusa STOPPED" {
  mkdir -p "$HOME/.savia/run/overnight-loop"
  run bash "$ADP" halt 1 REVOKED "x"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"native_state":"STOPPED"'* ]]
}
