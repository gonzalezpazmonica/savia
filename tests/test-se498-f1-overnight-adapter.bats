#!/usr/bin/env bats
# SE-498 F1 — bucle nocturno (S4) como ejecutor del plano de control (R4).
#
# Antes: el bucle lanzaba tareas aunque el plano de control estuviera parado y
# ningún adaptador podía matar la tarea en curso tras un `revoke`.
# Después: `check --executor overnight-loop` antes de cada lanzamiento (fail-closed),
# y `scripts/control-adapters/overnight-loop.sh` con halt/resume/status.

load fixtures/savia-control/setup

setup() {
  setup_control
  export OVERNIGHT_COHERENCE_GATE=off
  for f in overnight-sprint-loop.sh overnight-sprint-state.sh recursion-guard-export.sh; do
    cp "$SRC_ROOT/scripts/$f" "$R/scripts/"
  done
  mkdir -p "$R/scripts/control-adapters"
  if [[ -f "$SRC_ROOT/scripts/control-adapters/overnight-loop.sh" ]]; then
    cp "$SRC_ROOT/scripts/control-adapters/overnight-loop.sh" "$R/scripts/control-adapters/"
  fi
  LOOP="$R/scripts/overnight-sprint-loop.sh"
  ADP="$R/scripts/control-adapters/overnight-loop.sh"
  WS="$T/ws"
}

_tasks() {  # _tasks <id-sprint> → dos tareas pendientes
  python3 -I -c 'import json,sys; json.dump([{"id":1,"description":"uno","status":"pending"},{"id":2,"description":"dos","status":"pending"}], open(sys.argv[1],"w"))' "$T/tasks-$1.json"
}

_loop() {  # _loop <id-sprint> → bucle en dry-run
  run env SAVIA_WORKSPACE_DIR="$WS" bash "$LOOP" --sprint-id "$1" --tasks "$T/tasks-$1.json" --max-tasks 2 --dry-run
}

register_overnight() {
  mkdir -p "$SAVIA_CONTROL_DIR"
  printf '{"overnight-loop":{"adapter":"%s"}}' "$ADP" > "$SAVIA_CONTROL_DIR/executors.json"
}

@test "F1 S4: con el plano en PAUSED el bucle no lanza ninguna tarea" {
  _tasks p
  sc pause --reason "parar todo"
  _loop p
  echo "$output"
  [[ "$output" != *"DRY-RUN: would execute"* ]]
  [[ "$output" == *"CONTROL_HALTED"* ]]
  grep -q "LOOP_STOP reason=control_halted" "$WS/output/agent-runs/p-audit.log"
  ! grep -q "TASK_DONE" "$WS/output/agent-runs/p-audit.log"
}

@test "F1 S4 negativo: sin parada el bucle lanza las dos tareas" {
  _tasks n
  _loop n
  [ "$status" -eq 0 ]
  [[ "$output" == *"DRY-RUN: would execute task 1 'uno'"* ]]
  [[ "$output" == *"DRY-RUN: would execute task 2 'dos'"* ]]
}

@test "F1 S4: parada de otro ejecutor no frena al bucle; la del bucle sí" {
  _tasks o
  sc pause --scope executor:merge-sprint --reason x
  _loop o
  [[ "$output" == *"DRY-RUN: would execute task 1"* ]]
  _tasks q
  sc pause --scope executor:overnight-loop --reason y
  _loop q
  [[ "$output" != *"DRY-RUN: would execute"* ]]
}

@test "F1 S4: la parada entre dos tareas corta la segunda" {
  _tasks m
  cat > "$T/caller.sh" <<EOF
source "$LOOP"
run_agent_task() { echo "RAN \$2" >> "$T/ran-m"; [[ "\$2" == 1 ]] && python3 -I "$R/scripts/savia-control.py" pause --reason entre >/dev/null; return 0; }
SPRINT_ID=m; TASKS_FILE="$T/tasks-m.json"; MAX_TASKS=2
run_loop
EOF
  run env SAVIA_WORKSPACE_DIR="$WS" bash "$T/caller.sh"
  [ "$(cat "$T/ran-m")" = "RAN 1" ]
}

@test "F1 S4: un check que falla por error del plano (exit 2) también deniega" {
  _tasks e
  sc pause --reason x
  mkdir -p "$T/otro"
  run env SAVIA_WORKSPACE_DIR="$WS" SAVIA_CONTROL_DIR="$T/otro" bash "$LOOP" --sprint-id e --tasks "$T/tasks-e.json" --max-tasks 2 --dry-run
  [[ "$output" != *"DRY-RUN: would execute"* ]]
  [[ "$output" == *"CONTROL_HALTED"*"exit=2"* ]]
}

@test "F1 S4: sin python3 en PATH el bucle no lanza la tarea (fail-closed)" {
  _tasks y
  path_farm "$T/nopy" 'python3.*|python' /usr/local/bin /usr/bin /bin
  run env SAVIA_WORKSPACE_DIR="$WS" PATH="$T/nopy" bash "$LOOP" --sprint-id y --tasks "$T/tasks-y.json" --max-tasks 2 --dry-run
  [[ "$output" != *"DRY-RUN: would execute"* ]]
  [[ "$output" == *"CONTROL_HALTED"* ]]
}

@test "F1 adaptador: halt/resume/status devuelven el acuse que espera R4" {
  [ -x "$ADP" ]
  run "$ADP" halt 0 PAUSED "motivo -x"
  [ "$status" -eq 0 ]; [ "$(jget <(echo "$output") 'd["native_state"]')" = STOPPED ]
  run "$ADP" resume 0
  [ "$status" -eq 0 ]; [ "$(jget <(echo "$output") 'd["native_state"]')" = RUNNING ]
  run "$ADP" status
  [ "$status" -eq 0 ]; [ "$(jget <(echo "$output") 'd["native_state"]')" = RUNNING ]
  sc pause --reason x
  run "$ADP" status
  [ "$(jget <(echo "$output") 'd["native_state"]')" = STOPPED ]
  run "$ADP" otra
  [ "$status" -eq 2 ]
}

@test "F1 S4: pause propaga al adaptador y status sale 0; resume vuelve a RUNNING" {
  register_overnight
  run sc pause --reason x; [ "$status" -eq 0 ]
  run sc status; echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"EXECUTOR overnight-loop esperado=PAUSED nativo=STOPPED"* ]]
}

@test "F1 S4: revoke mata la tarea en curso; status sale 0; sin resume no relanza" {
  register_overnight
  _tasks k
  cat > "$T/caller.sh" <<EOF
source "$LOOP"
run_agent_task() { echo started > "$T/started-k"; sleep 20; echo finished > "$T/finished-k"; return 0; }
SPRINT_ID=k; TASKS_FILE="$T/tasks-k.json"; MAX_TASKS=2
run_loop
EOF
  env SAVIA_WORKSPACE_DIR="$WS" bash "$T/caller.sh" > "$T/loop-k.out" 2>&1 &
  loop_pid=$!
  for _ in $(seq 1 100); do [[ -e "$T/started-k" ]] && break; sleep 0.1; done
  [ -e "$T/started-k" ]
  run sc revoke --reason "revocar"; [ "$status" -eq 0 ]
  for _ in $(seq 1 100); do kill -0 "$loop_pid" 2>/dev/null || break; sleep 0.1; done
  ! kill -0 "$loop_pid" 2>/dev/null
  [ ! -e "$T/finished-k" ]
  grep -q "LOOP_STOP reason=control_halted" "$WS/output/agent-runs/k-audit.log"
  ! grep -q "TASK_DONE" "$WS/output/agent-runs/k-audit.log"
  run sc status; echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"EXECUTOR overnight-loop esperado=REVOKED nativo=STOPPED"* ]]
}

@test "F1 S4: pause deja terminar la tarea en curso (no la mata)" {
  register_overnight
  _tasks w
  cat > "$T/caller.sh" <<EOF
source "$LOOP"
run_agent_task() { echo started > "$T/started-w"; sleep 2; echo finished > "$T/finished-w"; return 0; }
SPRINT_ID=w; TASKS_FILE="$T/tasks-w.json"; MAX_TASKS=2
run_loop
EOF
  env SAVIA_WORKSPACE_DIR="$WS" bash "$T/caller.sh" > "$T/loop-w.out" 2>&1 &
  loop_pid=$!
  for _ in $(seq 1 100); do [[ -e "$T/started-w" ]] && break; sleep 0.1; done
  sc pause --reason x
  loop_rc=0; wait "$loop_pid" || loop_rc=$?
  [ "$loop_rc" -eq 6 ]   # parado por el plano tras la tarea en curso (r1 P2-4)
  [ -e "$T/finished-w" ]
  [ "$(grep -c TASK_DONE "$WS/output/agent-runs/w-audit.log")" -eq 1 ]
}

@test "F1 adaptador: halt REVOKED no mata un PID ajeno que no es timeout" {
  mkdir -p "$HOME/.savia/run/overnight-loop"
  sleep 20 &
  victim=$!
  echo "$victim" > "$HOME/.savia/run/overnight-loop/99999.pid"
  run "$ADP" halt 1 REVOKED x
  [ "$status" -eq 0 ]
  kill -0 "$victim"
  kill "$victim"
}

# ── Revisión r1, P1-1: el modo se decide por el modo, nunca por el texto del motivo ──

# _publish_task <pid>: fichero de PID tal como lo publica el bucle (PID y hora de arranque).
_publish_task() {
  mkdir -p "$HOME/.savia/run/overnight-loop"
  printf '%s %s\n' "$1" "$(LC_ALL=C ps -p "$1" -o lstart= | sed 's/^ *//')" \
    > "$HOME/.savia/run/overnight-loop/${2:-424242}.pid"
}

@test "F1 r1 P1-1: status con pause cuyo motivo contiene REVOKED y tarea viva → STOPPED" {
  timeout 20 sleep 20 &
  live=$!
  _publish_task "$live"
  sc pause --reason "como el REVOKED de ayer"
  run "$ADP" status
  kill "$live" 2>/dev/null || true
  echo "$output"
  [ "$(jget <(echo "$output") 'd["native_state"]')" = STOPPED ]
}

@test "F1 r1 P1-1 negativo: status con revoke y tarea viva → RUNNING (no ha parado)" {
  timeout 20 sleep 20 &
  live=$!
  _publish_task "$live"
  sc revoke --reason "revocar" >/dev/null
  run "$ADP" status
  kill "$live" 2>/dev/null || true
  [ "$(jget <(echo "$output") 'd["native_state"]')" = RUNNING ]
}

@test "F1 r1 P1-1: pause con «REVOKED» en el motivo entre el check y el PID no mata la tarea" {
  _tasks z
  # La pausa llega justo después del primer check (en el checkpoint previo al lanzamiento).
  cat > "$T/state-wrap.sh" <<EOF
#!/usr/bin/env bash
[[ "\$1" == checkpoint ]] && python3 -I "$R/scripts/savia-control.py" pause --reason "no es un REVOKED" >/dev/null
exec bash "$R/scripts/overnight-sprint-state.sh" "\$@"
EOF
  cat > "$T/caller.sh" <<EOF
source "$LOOP"
STATE_SCRIPT="$T/state-wrap.sh"
run_agent_task() { sleep 1; echo finished > "$T/finished-z"; return 0; }
SPRINT_ID=z; TASKS_FILE="$T/tasks-z.json"; MAX_TASKS=2
run_loop
EOF
  run env SAVIA_WORKSPACE_DIR="$WS" bash "$T/caller.sh"
  echo "$output"
  [ -e "$T/finished-z" ]
  [ "$(grep -c TASK_DONE "$WS/output/agent-runs/z-audit.log")" -eq 1 ]
}

# ── Revisión r1, P2-3: un PID obsoleto reutilizado por otro timeout no recibe TERM ──

@test "F1 r1 P2-3: halt REVOKED no mata un timeout cuyo arranque no coincide con el publicado" {
  timeout 20 sleep 20 &
  other=$!
  mkdir -p "$HOME/.savia/run/overnight-loop"
  printf '%s Thu Jan  1 00:00:00 1970\n' "$other" > "$HOME/.savia/run/overnight-loop/99998.pid"
  run "$ADP" halt 1 REVOKED x
  [ "$status" -eq 0 ]
  kill -0 "$other"
  kill "$other"
}

@test "F1 r1 P2-3: halt REVOKED no mata un timeout publicado sin hora de arranque" {
  timeout 20 sleep 20 &
  other=$!
  mkdir -p "$HOME/.savia/run/overnight-loop"
  printf '%s\n' "$other" > "$HOME/.savia/run/overnight-loop/99997.pid"
  run "$ADP" halt 1 REVOKED x
  kill -0 "$other"
  kill "$other"
}

@test "F1 r1 P2-3 negativo: halt REVOKED sí mata el timeout con PID y arranque que coinciden" {
  timeout 20 sleep 20 &
  live=$!
  _publish_task "$live"
  run "$ADP" halt 1 REVOKED x
  [ "$status" -eq 0 ]
  for _ in $(seq 1 50); do kill -0 "$live" 2>/dev/null || break; sleep 0.1; done
  ! kill -0 "$live" 2>/dev/null
}

# ── Revisión r1, P2-4: parado por el plano no se confunde con terminado bien ──

@test "F1 r1 P2-4: bucle parado por el plano sale con 6 y LOOP_END halted=1" {
  _tasks h
  sc pause --reason "parar"
  _loop h
  [ "$status" -eq 6 ]
  grep -q "LOOP_END .* halted=1" "$WS/output/agent-runs/h-audit.log"
}

@test "F1 r1 P2-4 negativo: bucle que termina bien sale con 0 y LOOP_END halted=0" {
  _tasks g
  _loop g
  [ "$status" -eq 0 ]
  grep -q "LOOP_END .* halted=0" "$WS/output/agent-runs/g-audit.log"
}

@test "AUD13: si falla TERM no acusa STOPPED con la tarea viva" {
  timeout 20 sleep 20 &
  live=$!
  _publish_task "$live"
  cat > "$T/fail-kill.sh" <<'SH'
kill() { return 1; }
SH
  run env BASH_ENV="$T/fail-kill.sh" "$ADP" halt 1 REVOKED x
  result=$status
  kill "$live"
  if wait "$live" 2>/dev/null; then :; fi
  [ "$result" -ne 0 ]
}
