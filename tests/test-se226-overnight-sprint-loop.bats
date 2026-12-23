#!/usr/bin/env bats
# SE-226 — overnight-sprint-loop.sh smoke tests

load fixtures/savia-control/setup

setup() {
    cd "$BATS_TEST_DIRNAME/.."
    # El bucle consulta el plano de control (SE-498 F1) desde la ubicación del script:
    # se ejecuta una copia en un repo temporal, nunca contra ~/.savia ni la marca real.
    setup_control
    agent_branch_fixture
    for f in overnight-sprint-loop.sh overnight-sprint-state.sh recursion-guard-export.sh savia-double-optin-check.sh; do
        cp -p "$SRC_ROOT/scripts/$f" "$R/scripts/"
    done
    LOOP="$R/scripts/overnight-sprint-loop.sh"
    STATE="$R/scripts/overnight-sprint-state.sh"
}

@test "overnight-sprint-loop.sh exists and is executable" {
    [[ -x "$LOOP" ]]
}

@test "overnight-sprint-state.sh exists and is executable" {
    [[ -x "$STATE" ]]
}

@test "loop has set -uo pipefail" {
    grep -q "set -uo pipefail" "$LOOP"
}

@test "state has set -uo pipefail" {
    grep -q "set -uo pipefail" "$STATE"
}

@test "loop --help or no args exits non-zero with usage hint" {
    run bash "$LOOP"
    [[ "$status" -ne 0 ]] || [[ "$output" =~ [Uu]sage ]]
}

@test "state --self-test exits 0" {
    run bash "$STATE" --self-test
    [[ "$status" -eq 0 ]]
}

@test "loop handles missing sprint-id gracefully" {
    run bash "$LOOP" --tasks /tmp/nonexistent.json
    [[ "$status" -ne 0 ]]
}

@test "loop handles dry-run with synthetic tasks" {
    tmpdir="$BATS_TEST_TMPDIR"
    echo '[{"id":1,"description":"test","status":"pending"}]' > "$tmpdir/tasks.json"
    run env GIT_DIR="$AGENT_GIT_DIR" SAVIA_WORKSPACE_DIR="$tmpdir/ws" \
        bash "$LOOP" --sprint-id "test-smoke" --tasks "$tmpdir/tasks.json" --max-tasks 1 --dry-run
    # dry-run should succeed
    [[ "$status" -eq 0 ]]
    [[ -f "$tmpdir/ws/output/agent-runs/test-smoke/state.json" ]]
    # y la tarea pasó el plano de control (no basta con que se inicialice el estado)
    [[ "$output" == *"DRY-RUN: would execute task 1 'test'"* ]]
}

# ── SE-350 Coherence Court wiring ───────────────────────────────────────────

@test "loop references coherence-court.sh wiring functions" {
    grep -q "_coherence_register" "$LOOP"
    grep -q "_coherence_gate" "$LOOP"
}

@test "loop calls _coherence_register after TASK_DONE" {
    grep -q '_coherence_register "\$sprint_id" "\$task_id" "\$description"' "$LOOP"
}

@test "loop calls _coherence_gate at LOOP_END" {
    grep -q "_coherence_gate \"\$sprint_id\"" "$LOOP"
}

@test "coherence wiring is off-by-default non-blocking (OVERNIGHT_COHERENCE_GATE=off)" {
    tmpdir=$(mktemp -d)
    export OVERNIGHT_COHERENCE_GATE=off
    # El bucle deriva AGENT_RUNS_DIR de aquí: el audit log queda en $tmpdir/output/agent-runs.
    export SAVIA_WORKSPACE_DIR="$tmpdir"
    echo '[{"id":1,"description":"test","status":"pending"}]' > "$tmpdir/tasks.json"
    export GIT_DIR="$AGENT_GIT_DIR"
    run bash "$LOOP" --sprint-id "coh-smoke" --tasks "$tmpdir/tasks.json" --max-tasks 1 --dry-run
    # la tarea arrancó de verdad (si no, el test no prueba el cableado de coherencia)
    grep -q "TASK_START task_id=1" "$tmpdir/output/agent-runs/coh-smoke-audit.log"
    # TASK_START se anota antes de consultar el plano de control: hace falta TASK_DONE
    grep -q "TASK_DONE task_id=1" "$tmpdir/output/agent-runs/coh-smoke-audit.log"
    unset OVERNIGHT_COHERENCE_GATE
    rm -rf "$tmpdir"
    [[ "$status" -eq 0 ]]
}

@test "coherence premises registry works (integration with coherence-court.sh)" {
    tmpdir=$(mktemp -d)
    export COHERENCE_PREMISES_DIR="$tmpdir/data"
    mkdir -p "$tmpdir/data"
    bash "$SRC_ROOT/scripts/coherence-court.sh" premises coh-flow init >/dev/null
    pid=$(bash "$SRC_ROOT/scripts/coherence-court.sh" premises coh-flow add decision "t1" --stage task-1)
    [[ -n "$pid" ]]
    out=$(bash "$SRC_ROOT/scripts/coherence-court.sh" premises coh-flow list --json)
    echo "$out" | python3 -c "import sys,json; rows=json.load(sys.stdin); assert len(rows)==1, rows"
    bash "$SRC_ROOT/scripts/coherence-court.sh" premises coh-flow list | grep -q "t1"
    rm -rf "$tmpdir"
}

