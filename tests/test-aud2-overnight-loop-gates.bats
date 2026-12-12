#!/usr/bin/env bats
# Auditoría externa aud2 (overnight-sprint): puertas del bucle nocturno que faltaban.
#   P1-1 doble opt-in en el punto de entrada · P1-2 rama agent/* antes de cada tarea
#   P1-3 checkpoint fallido no lanza la tarea · P2-1 tope 3 de fallos · P2-2 contador persistido
#   P2-3 estado corrupto no es éxito · P2-4 sprint-id sin salir de agent-runs
# Todo en un repo temporal; nunca toca red, ~/.savia ni los repos reales.

load fixtures/savia-control/setup

setup() {
    setup_control
    export OVERNIGHT_COHERENCE_GATE=off
    unset SAVIA_TESTING OVERNIGHT_SPRINT_ENABLED
    for f in overnight-sprint-loop.sh overnight-sprint-state.sh recursion-guard-export.sh savia-double-optin-check.sh; do
        cp -p "$SRC_ROOT/scripts/$f" "$R/scripts/"
    done
    LOOP="$R/scripts/overnight-sprint-loop.sh"
    STATE="$R/scripts/overnight-sprint-state.sh"
    WS="$T/ws"
    python3 -I -c 'import json,sys; json.dump([{"id":1,"description":"uno","status":"pending"},{"id":2,"description":"dos","status":"pending"}], open(sys.argv[1],"w"))' "$T/tasks.json"
    MARK="$T/ran"
}

# ws_on <rama>: el espacio de trabajo es un repo git en esa rama.
ws_on() { git init -q -b "$1" "$WS"; }

# Llamador que fuente el bucle y redefine la tarea: deja una marca por tarea ejecutada.
mk_caller() {
    cat > "$T/caller.sh" <<EOF
source "$LOOP"
run_agent_task() { echo "\$2" >> "$MARK"; return \${TASK_RC:-0}; }
SPRINT_ID=s; TASKS_FILE="$T/tasks.json"; MAX_TASKS=\${MT:-2}
CONFIRM_AUTONOMOUS=\${CONFIRM:-0}
run_loop
EOF
}

run_caller() { run env SAVIA_WORKSPACE_DIR="$WS" "$@" bash "$T/caller.sh"; }

# ── P1-1: doble opt-in ───────────────────────────────────────────────────────
@test "P1-1: sin variable ni --confirm-autonomous el bucle no lanza ninguna tarea" {
    ws_on agent/x; mk_caller
    run_caller
    echo "status=$status output=$output"
    [[ "$status" -ne 0 ]]
    [[ ! -e "$MARK" ]]
}

@test "P1-1: solo la variable (sin flag) no basta" {
    ws_on agent/x; mk_caller
    run_caller OVERNIGHT_SPRINT_ENABLED=true
    [[ "$status" -ne 0 ]]
    [[ ! -e "$MARK" ]]
}

@test "P1-1: solo el flag (sin variable) no basta" {
    ws_on agent/x; mk_caller
    run_caller CONFIRM=1
    [[ "$status" -ne 0 ]]
    [[ ! -e "$MARK" ]]
}

@test "P1-1: ejecutable directo sin opt-in no ejecuta la tarea y el parser acepta --confirm-autonomous" {
    ws_on agent/x
    run env SAVIA_WORKSPACE_DIR="$WS" bash "$LOOP" --sprint-id d --tasks "$T/tasks.json" --max-tasks 1 --dry-run
    [[ "$status" -ne 0 ]]
    [[ "$output" != *"DRY-RUN: would execute"* ]]
    run env SAVIA_WORKSPACE_DIR="$WS" OVERNIGHT_SPRINT_ENABLED=true bash "$LOOP" --sprint-id d --tasks "$T/tasks.json" --max-tasks 1 --dry-run --confirm-autonomous
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"DRY-RUN: would execute task 1"* ]]
}

@test "P1-1 positivo: variable + flag + rama agent/* ejecutan las dos tareas" {
    ws_on agent/x; mk_caller
    run_caller OVERNIGHT_SPRINT_ENABLED=true CONFIRM=1
    [[ "$status" -eq 0 ]]
    [[ "$(wc -l < "$MARK")" -eq 2 ]]
}

# ── P1-2: rama ───────────────────────────────────────────────────────────────
@test "P1-2: en main no se lanza la tarea" {
    ws_on main; mk_caller
    run_caller OVERNIGHT_SPRINT_ENABLED=true CONFIRM=1
    echo "status=$status output=$output"
    [[ "$status" -ne 0 ]]
    [[ ! -e "$MARK" ]]
}

@test "P1-2: una rama que solo contiene agent/ en medio no vale" {
    ws_on feature/agent/x; mk_caller
    run_caller OVERNIGHT_SPRINT_ENABLED=true CONFIRM=1
    [[ "$status" -ne 0 ]]
    [[ ! -e "$MARK" ]]
}

@test "P1-2: espacio de trabajo que no es repo git (fail-closed)" {
    mkdir -p "$WS"; mk_caller
    run_caller OVERNIGHT_SPRINT_ENABLED=true CONFIRM=1
    [[ "$status" -ne 0 ]]
    [[ ! -e "$MARK" ]]
}

@test "P1-2: si la tarea cambia a main, la siguiente no se lanza" {
    ws_on agent/x
    cat > "$T/caller.sh" <<EOF
source "$LOOP"
run_agent_task() { echo "\$2" >> "$MARK"; git -C "$WS" checkout -q -b main2; return 0; }
SPRINT_ID=s; TASKS_FILE="$T/tasks.json"; MAX_TASKS=2; CONFIRM_AUTONOMOUS=1
run_loop
EOF
    run_caller OVERNIGHT_SPRINT_ENABLED=true
    [[ "$status" -ne 0 ]]
    [[ "$(wc -l < "$MARK")" -eq 1 ]]
}

# ── P1-3: checkpoint ─────────────────────────────────────────────────────────
@test "P1-3: sin jq el checkpoint falla y la tarea no se lanza" {
    ws_on agent/x; mk_caller
    path_farm "$T/nojq" 'jq' /usr/local/bin /usr/bin /bin
    run_caller OVERNIGHT_SPRINT_ENABLED=true CONFIRM=1 PATH="$T/nojq"
    echo "status=$status output=$output"
    [[ "$status" -ne 0 ]]
    [[ ! -e "$MARK" ]]
}

# ── P2-1: tope de fallos ─────────────────────────────────────────────────────
@test "P2-1: AGENT_MAX_CONSECUTIVE_FAILURES=4 se rechaza (tope 3)" {
    ws_on agent/x; mk_caller
    run_caller OVERNIGHT_SPRINT_ENABLED=true CONFIRM=1 AGENT_MAX_CONSECUTIVE_FAILURES=4
    [[ "$status" -ne 0 ]]
    [[ "$output" == *AGENT_MAX_CONSECUTIVE_FAILURES* ]]
    [[ ! -e "$MARK" ]]
}

# ── P2-2: contador persistido ────────────────────────────────────────────────
@test "P2-2: al reanudar con 3 fallos persistidos el bucle aborta sin lanzar tareas" {
    ws_on agent/x; mk_caller
    d="$WS/output/agent-runs/s"; mkdir -p "$d"
    python3 -I -c 'import json,sys; json.dump({"sprint_id":"s","started_at":"x","last_checkpoint":"x","consecutive_failures":3,"model_escalations":0,"tasks":[{"id":1,"description":"a","status":"failed"},{"id":2,"description":"b","status":"pending"}]}, open(sys.argv[1],"w"))' "$d/state.json"
    run_caller OVERNIGHT_SPRINT_ENABLED=true CONFIRM=1
    [[ ! -e "$MARK" ]]
    [[ "$status" -ne 0 ]]
}

# ── P2-3: estado corrupto ────────────────────────────────────────────────────
@test "P2-3: state.json inválido no termina como éxito" {
    ws_on agent/x; mk_caller
    d="$WS/output/agent-runs/s"; mkdir -p "$d"
    echo '{no es json' > "$d/state.json"
    run_caller OVERNIGHT_SPRINT_ENABLED=true CONFIRM=1
    echo "status=$status output=$output"
    [[ "$status" -ne 0 ]]
    [[ "$output" != *"loop complete"* ]]
    [[ ! -e "$MARK" ]]
}

# ── P2-4: sprint-id ──────────────────────────────────────────────────────────
@test "P2-4: state init rechaza --sprint-id con recorrido y no crea nada fuera" {
    export AGENT_RUNS_DIR="$T/runs"; mkdir -p "$AGENT_RUNS_DIR"
    run bash "$STATE" init --sprint-id '../../escapa' --tasks-file "$T/tasks.json"
    [[ "$status" -ne 0 ]]
    [[ ! -e "$T/escapa" ]]
    for bad in '..' '.' 'a/b' '.oculto' ''; do
        run bash "$STATE" init --sprint-id "$bad" --tasks-file "$T/tasks.json"
        [[ "$status" -ne 0 ]]
    done
}

@test "P2-4: el bucle rechaza --sprint-id con recorrido" {
    ws_on agent/x
    run env SAVIA_WORKSPACE_DIR="$WS" OVERNIGHT_SPRINT_ENABLED=true bash "$LOOP" --sprint-id '../../escapa' --tasks "$T/tasks.json" --max-tasks 1 --dry-run --confirm-autonomous
    [[ "$status" -ne 0 ]]
    [[ "$output" != *"DRY-RUN: would execute"* ]]
    [[ ! -e "$T/escapa" && ! -e "$WS/escapa" ]]
}

@test "P2-3: state init sobre un state.json corrupto existente falla en vez de saltarse" {
    export AGENT_RUNS_DIR="$T/runs"; mkdir -p "$AGENT_RUNS_DIR/s"
    echo '{no es json' > "$AGENT_RUNS_DIR/s/state.json"
    run bash "$STATE" init --sprint-id s --tasks-file "$T/tasks.json"
    [[ "$status" -ne 0 ]]
}

@test "P2-3: state.json válido pero con tareas ilegibles no termina como «sin tareas»" {
    ws_on agent/x; mk_caller
    d="$WS/output/agent-runs/s"; mkdir -p "$d"
    echo '{"consecutive_failures":0,"tasks":5}' > "$d/state.json"
    run_caller OVERNIGHT_SPRINT_ENABLED=true CONFIRM=1
    echo "status=$status output=$output"
    [[ "$status" -ne 0 ]]
    [[ "$output" != *"loop complete"* ]]
    [[ ! -e "$MARK" ]]
}

@test "P2-3: state.json que se corrompe a mitad del sprint aborta con error, no como fin normal" {
    ws_on agent/x
    cat > "$T/caller.sh" <<EOF
source "$LOOP"
run_agent_task() { echo "\$2" >> "$MARK"; echo '{roto' > "$WS/output/agent-runs/s/state.json"; return 0; }
SPRINT_ID=s; TASKS_FILE="$T/tasks.json"; MAX_TASKS=2; CONFIRM_AUTONOMOUS=1
run_loop
EOF
    run_caller OVERNIGHT_SPRINT_ENABLED=true
    echo "status=$status output=$output"
    [[ "$status" -ne 0 ]]
    [[ "$output" != *"loop complete"* ]]
}
