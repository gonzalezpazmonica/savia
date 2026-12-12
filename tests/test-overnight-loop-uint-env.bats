#!/usr/bin/env bats
# review-1673 P2-2 — el bucle nocturno no evalúa como aritmética los límites que
# llegan del entorno o de la línea de órdenes.
#
# Antes: AGENT_TASK_TIMEOUT_MINUTES entraba sin validar en $(( TASK_TIMEOUT_MIN * 60 )).
# Bash evalúa los subíndices dentro de $(( )), [[ -ge ]] y compañía, así que
# AGENT_TASK_TIMEOUT_MINUTES='HOME[$(touch X)]' ejecutaba `touch X`. Igual con
# AGENT_MAX_CONSECUTIVE_FAILURES y --max-tasks en [[ … -ge … ]]. Un `010` se leía
# en octal (8 minutos) y un `-1` o un valor enorme llegaban a timeout(1).
# Ahora: un entero decimal sin ceros a la izquierda y con tope; si no, el bucle
# para con un mensaje que nombra la variable y no lanza ninguna tarea.
# Ref: ~/.savia lecciones L1 (clase), docs/evidence/mutacion/20261129-barridos-b-supervivientes.md

load fixtures/savia-control/setup

setup() {
    cd "$BATS_TEST_DIRNAME/.."
    # El bucle consulta el plano de control (SE-498 F1) desde la ubicación del script:
    # se ejecuta una copia en un repo temporal, nunca contra ~/.savia ni la marca real.
    setup_control
    agent_branch_fixture
    for f in overnight-sprint-loop.sh overnight-sprint-state.sh recursion-guard-export.sh savia-double-optin-check.sh; do
        cp "$SRC_ROOT/scripts/$f" "$R/scripts/"
    done
    LOOP="$R/scripts/overnight-sprint-loop.sh"
    export OVERNIGHT_COHERENCE_GATE=off
    python3 -I -c 'import json,sys; json.dump([{"id":1,"description":"tarea normal","status":"pending"}], open(sys.argv[1],"w"))' "$T/tasks.json"
    # Centinela creado hoy: no puede existir antes del test.
    SENTINEL="$T/PWNED-$(date +%Y%m%d)-$$"
    [[ ! -e "$SENTINEL" ]]
}

# _loop <sprint> [VAR=valor ...] [-- args extra del bucle]
_loop() {
    local sid="$1"; shift
    local envs=() extra=()
    while [[ $# -gt 0 && "$1" != "--" ]]; do envs+=("$1"); shift; done
    [[ "${1:-}" == "--" ]] && { shift; extra=("$@"); }
    run env GIT_DIR="$AGENT_GIT_DIR" SAVIA_WORKSPACE_DIR="$T/ws-$sid" "${envs[@]}" \
        bash "$LOOP" --sprint-id "$sid" --tasks "$T/tasks.json" --dry-run "${extra[@]}" --max-tasks "${MT:-1}"
}

_assert_rejected() { # _assert_rejected <nombre de la variable>
    echo "status=$status output=$output"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"$1"* ]]
    [[ "$output" != *"DRY-RUN: would execute"* ]]
    [[ ! -e "$T/ws-$sid/output/agent-runs/$sid-audit.log" ]] || \
        ! grep -q TASK_START "$T/ws-$sid/output/agent-runs/$sid-audit.log"
}

@test "P2-2: AGENT_TASK_TIMEOUT_MINUTES con subíndice \$(…) no ejecuta nada y para" {
    sid=inj
    _loop "$sid" "AGENT_TASK_TIMEOUT_MINUTES=HOME[\$(touch $SENTINEL)]"
    [[ ! -e "$SENTINEL" ]]
    _assert_rejected AGENT_TASK_TIMEOUT_MINUTES
}

@test "P2-2: AGENT_TASK_TIMEOUT_MINUTES=010 (octal) se rechaza" {
    sid=oct
    _loop "$sid" AGENT_TASK_TIMEOUT_MINUTES=010
    _assert_rejected AGENT_TASK_TIMEOUT_MINUTES
}

@test "P2-2: AGENT_TASK_TIMEOUT_MINUTES=-1 se rechaza" {
    sid=neg
    _loop "$sid" AGENT_TASK_TIMEOUT_MINUTES=-1
    _assert_rejected AGENT_TASK_TIMEOUT_MINUTES
}

@test "P2-2: AGENT_TASK_TIMEOUT_MINUTES enorme (desbordaría 64 bits) se rechaza" {
    sid=big
    _loop "$sid" AGENT_TASK_TIMEOUT_MINUTES=99999999999999999999
    _assert_rejected AGENT_TASK_TIMEOUT_MINUTES
}

@test "P2-2: AGENT_TASK_TIMEOUT_MINUTES=0 (timeout sin límite) se rechaza" {
    sid=zero
    _loop "$sid" AGENT_TASK_TIMEOUT_MINUTES=0
    _assert_rejected AGENT_TASK_TIMEOUT_MINUTES
}

@test "P2-2: AGENT_TASK_TIMEOUT_MINUTES vacío se rechaza, no cae al valor por defecto" {
    sid=empty
    _loop "$sid" AGENT_TASK_TIMEOUT_MINUTES=
    _assert_rejected AGENT_TASK_TIMEOUT_MINUTES
}

@test "P2-2: AGENT_MAX_CONSECUTIVE_FAILURES con subíndice \$(…) no ejecuta nada y para" {
    sid=finj
    _loop "$sid" "AGENT_MAX_CONSECUTIVE_FAILURES=HOME[\$(touch $SENTINEL)]"
    [[ ! -e "$SENTINEL" ]]
    _assert_rejected AGENT_MAX_CONSECUTIVE_FAILURES
}

@test "P2-2: --max-tasks con subíndice \$(…) no ejecuta nada y para" {
    sid=minj
    MT="HOME[\$(touch $SENTINEL)]" _loop "$sid"
    [[ ! -e "$SENTINEL" ]]
    _assert_rejected max-tasks
}

@test "P2-2 positivo: AGENT_TASK_TIMEOUT_MINUTES=30 llega a timeout(1) como 1800 s" {
    sid=ok
    mkdir -p "$T/bin"
    printf '#!/usr/bin/env bash\necho "$1" > "%s"\nshift\nexec "$@"\n' "$T/secs" > "$T/bin/timeout"
    chmod +x "$T/bin/timeout"
    _loop "$sid" AGENT_TASK_TIMEOUT_MINUTES=30 AGENT_MAX_CONSECUTIVE_FAILURES=3 PATH="$T/bin:$PATH"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"DRY-RUN: would execute task 1 'tarea normal'"* ]]
    [[ "$(cat "$T/secs")" == 1800 ]]
}

@test "r1 P2-1: el bucle valida enteros con scripts/lib/uint.sh, sin validador propio" {
    src="$SRC_ROOT/scripts/overnight-sprint-loop.sh"
    grep -q 'lib/uint.sh' "$src"
    run grep -nE '^_(check_uint_range|require_uint|uint_[a-z_]*)\(\)' "$src"
    [ "$status" -eq 1 ]
    run grep -c 'require_uint' "$src"
    [ "$output" -ge 3 ]
}

@test "r1 P2-1: sin scripts/lib/uint.sh el bucle falla cerrado y no lanza tareas" {
    mv "$R/scripts/lib/uint.sh" "$T/uint.sh.fuera"
    [[ ! -e "$R/scripts/lib/uint.sh" ]]
    _loop nolib
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"uint.sh"* ]]
    [[ "$output" != *"DRY-RUN: would execute"* ]]
}
