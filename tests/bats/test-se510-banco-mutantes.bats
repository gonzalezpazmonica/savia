#!/usr/bin/env bats
# Auditoría de mutación de #1705 (d1547e89f): scripts/hook_dispatch_bench.py y su
# envoltorio scripts/hook-dispatch-bench.sh (SE-510 S1, Apéndice A y D4).
# Cada test mata al menos un mutante que sobrevivía a la suite de la PR
# (tests/bats/test-se510-hook-dispatch-bench.bats); el número va en el nombre.
# Ref: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md (D4, Apéndice A),
#      docs/evidence/mutacion/pr1705-se510-banco.md.
# Todo corre en BATS_TEST_TMPDIR con settings y hooks de prueba; nunca los reales.

setup() {
    REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    BENCH="$REPO/scripts/hook-dispatch-bench.sh"
    T="$BATS_TEST_TMPDIR"
    mkdir -p "$T/proj/.claude" "$T/h" "$T/out"
    S="$T/proj/.claude/settings.json"
}

mkhook() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$T/h/$1.sh"; chmod +x "$T/h/$1.sh"; }
settings() { printf '%s\n' "$1" > "$S"; }
counts_json() { bash "$BENCH" counts --settings "$S"; }
# run_json <tool> <mode> [rounds]: deja el JSON en $output
bench_run() {
    run bash "$BENCH" run --settings "$S" --project-dir "$T/proj" --tool "$1" \
        --rounds "${3:-1}" --mode "$2" --json
}
jq_py() { python3 -c "import json,sys; d=json.loads(sys.argv[1]); $1" "$output"; }

budget() { # $1 = sustituciones JSON opcionales
    python3 -c "
import json,sys
b={'wall_p95_ms_max':150,'parallel_baseline_wall_ms':150,'parallel_regression_max':0.10,
   'serial_baseline_cpu_ms':730,'cpu_reduction_min':0.50}
b.update(json.loads(sys.argv[1] or '{}')); print(json.dumps(b))" "${1:-}" > "$T/b.json"
}
results() { # $1 = wall_ms (JSON), $2 = cpu_mean_ms (JSON)
    printf '{"dispatcher":{"wall_ms":%s,"cpu_ms":[1],"cpu_mean_ms":%s}}\n' "$1" "$2" > "$T/r.json"
}
check() { run bash "$BENCH" check --budget "$T/b.json" --results "$T/r.json"; }

# ── A1: qué grupos y qué hooks cuentan ────────────────────────────────────
@test "M05: un grupo sin clave matcher casa con todas las herramientas" {
    settings '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"x"}]}]}}'
    output="$(counts_json)"
    jq_py "assert d['per_tool']['Bash']['PreToolUse']==1, d; assert d['per_tool']['Read']['PreToolUse']==1, d"
}

@test "M04: un matcher que no es regex válida no casa (no suma hooks)" {
    settings '{"hooks":{"PreToolUse":[{"matcher":"(Bash","hooks":[{"type":"command","command":"x"}]}]}}'
    output="$(counts_json)"
    jq_py "assert d['per_tool']['Bash']['PreToolUse']==0, d; assert d['events']['PreToolUse']==1, d"
}

@test "M06: un hook sin type se lanza como command" {
    mkhook a 'echo x >> "$LOGDIR/ran.txt"'
    settings "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"command\":\"bash $T/h/a.sh\"}]}]}}"
    LOGDIR="$T/out" bench_run Bash serial
    [ "$status" -eq 0 ]
    jq_py "assert d['hooks']==1, d"
    [ "$(grep -c . "$T/out/ran.txt")" -eq 1 ]
}

@test "M07: un hook de type prompt no se lanza ni cuenta como proceso" {
    mkhook a 'exit 0'
    settings "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"prompt\",\"prompt\":\"p\",\"command\":\"bash $T/h/a.sh\"},{\"type\":\"command\",\"command\":\"bash $T/h/a.sh\"}]}]}}"
    bench_run Bash serial
    [ "$status" -eq 0 ]
    jq_py "assert d['hooks']==1, d"
}

# ── D4: entrada de la herramienta medida ──────────────────────────────────
@test "M09: la entrada lleva el tool_name y el tool_input de la herramienta medida (Edit)" {
    mkhook a 'cat > "$LOGDIR/in.json"'
    settings "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Edit\",\"hooks\":[{\"type\":\"command\",\"command\":\"bash $T/h/a.sh\"}]}]}}"
    LOGDIR="$T/out" bench_run Edit serial
    [ "$status" -eq 0 ]
    run python3 -c "
import json,sys; d=json.load(open(sys.argv[1]))
assert d['tool_name']=='Edit', d
assert d['hook_event_name']=='PreToolUse', d
assert d['tool_input']['file_path'].startswith(sys.argv[2]+'/'), d
assert {'old_string','new_string'} <= set(d['tool_input']), d
" "$T/out/in.json" "$T/proj"
    [ "$status" -eq 0 ]
}

# ── D4: CPU y códigos de salida ───────────────────────────────────────────
@test "M11: la CPU incluye el tiempo de sistema de los hijos (sys, no solo user)" {
    # Determinista: el hijo (nieto del banco) lee /dev/zero en bloques de 1 MiB hasta que SU
    # propio tiempo de sistema llega a 0,4 s. Casi todo es sys (el kernel rellena el búfer) y
    # la duración no depende de la velocidad de la máquina ni de la carga del runner.
    mkhook a 'exec python3 -c "
import os, sys
fd = os.open(\"/dev/zero\", os.O_RDONLY)
while os.times().system < 0.4:
    os.read(fd, 1 << 20)
"'
    settings "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"bash $T/h/a.sh\"}]}]}}"
    bench_run Bash serial
    [ "$status" -eq 0 ]
    # sys >= 400 ms garantizado por el propio hijo; un banco que sumara solo user quedaría
    # muy por debajo (user del bucle: unos pocos ms).
    jq_py "assert d['serial']['cpu_mean_ms']>=380, d"
}

@test "M14: exit2 cuenta solo los exit 2; nonzero cuenta el exit 1 también" {
    mkhook a 'exit 2'; mkhook b 'exit 1'; mkhook c 'exit 0'
    settings "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"bash $T/h/a.sh\"},{\"type\":\"command\",\"command\":\"bash $T/h/b.sh\"},{\"type\":\"command\",\"command\":\"bash $T/h/c.sh\"}]}]}}"
    bench_run Bash both
    [ "$status" -eq 0 ]
    jq_py "
for m in ('serial','parallel'):
    assert d[m]['exit2']==1, d
    assert d[m]['nonzero']==2, d"
}

@test "M12 M13 M15: en paralelo cada hook colgado se corta a los 30 s desde su lanzamiento y cuenta como no cero" {
    # dos hooks que no terminan: el plazo corre a la vez para los dos, no uno tras otro
    mkhook a 'exec sleep 120'; mkhook b 'exec sleep 120'; mkhook c 'exit 0'
    settings "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"exec bash $T/h/a.sh\"},{\"type\":\"command\",\"command\":\"exec bash $T/h/b.sh\"},{\"type\":\"command\",\"command\":\"exec bash $T/h/c.sh\"}]}]}}"
    bench_run Bash parallel
    [ "$status" -eq 0 ]
    jq_py "
m=d['parallel']
assert m['nonzero']==2, d
assert m['exit2']==0, d
assert 29000 <= m['wall_p95_ms'] < 45000, d"
}

# ── run: fallo cerrado ante entradas inválidas ────────────────────────────
@test "M26: rounds 0 falla cerrado (exit 2), no da un resumen vacío" {
    settings '{"hooks":{"PreToolUse":[]}}'
    run bash "$BENCH" run --settings "$S" --project-dir "$T/proj" --tool Bash --rounds 0
    [ "$status" -eq 2 ]
    [[ "$output" == *"rounds"* ]]
}

@test "M28: settings sin bloque hooks o con hooks que no es objeto falla cerrado (exit 2)" {
    settings '{}'
    run bash "$BENCH" counts --settings "$S"
    [ "$status" -eq 2 ]
    [[ "$output" == *"hooks"* ]]
    settings '{"hooks":[]}'
    run bash "$BENCH" run --settings "$S" --project-dir "$T/proj" --tool Bash --rounds 1
    [ "$status" -eq 2 ]
    [[ "$output" == *"hooks"* ]]
}

@test "M29: project-dir inexistente falla cerrado (exit 2) con motivo" {
    settings '{"hooks":{"PreToolUse":[]}}'
    run bash "$BENCH" run --settings "$S" --project-dir "$T/no-existe" --tool Bash --rounds 1
    [ "$status" -eq 2 ]
    [[ "$output" == *"project-dir"* ]]
}

# ── check: límites del presupuesto ────────────────────────────────────────
@test "M17: p95 por rango más cercano con 10 muestras toma la décima (una cola de 400 rompe)" {
    budget; results "[100,100,100,100,100,100,100,100,100,400]" 300
    check
    [ "$status" -eq 1 ]
    [[ "$output" == *"FALLA wall_p95"* ]]
}

@test "M18: pared p95 igual al límite (150 ms) pasa" {
    budget; results "[150]" 300
    check
    [ "$status" -eq 0 ]
    [[ "$output" == *"PASA  wall_p95"* ]]
}

@test "M19: CPU igual al tope (730 x 0,5 = 365 ms) pasa" {
    budget; results "[100]" 365
    check
    [ "$status" -eq 0 ]
    [[ "$output" == *"PASA  cpu"* ]]
}

@test "M20: pared un 5 % peor que la línea base en paralelo cabe en el 10 %" {
    budget '{"parallel_baseline_wall_ms":100}'; results "[105]" 300
    check
    [ "$status" -eq 0 ]
    [[ "$output" == *"PASA  regresión"* ]]
}

@test "M24: un booleano en el presupuesto o en cpu_mean_ms no es un número (exit 2)" {
    budget '{"wall_p95_ms_max":true}'; results "[100]" 300
    check
    [ "$status" -eq 2 ]
    budget; results "[100]" true
    check
    [ "$status" -eq 2 ]
}

@test "M25: muestras de pared que no son números fallan cerrado (exit 2)" {
    budget; results '["100"]' 300
    check
    [ "$status" -eq 2 ]
    [[ "$output" == *"wall_ms"* ]]
    results '[true]' 300
    check
    [ "$status" -eq 2 ]
}
