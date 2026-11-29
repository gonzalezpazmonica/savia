#!/usr/bin/env bats
# SE-510 S1 (Apéndice A, spec:219) y D4: banco de latencia por llamada.
# Todo corre sobre un settings.json y unos hooks de prueba en un árbol temporal;
# nunca contra los hooks reales ni el HOME real.

setup() {
    REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    BENCH="$REPO/scripts/hook-dispatch-bench.sh"
    T="$(mktemp -d)"
    mkdir -p "$T/proj/.claude" "$T/h" "$T/out"
}
teardown() { rm -rf "$T"; }

mkhook() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$T/h/$1.sh"; chmod +x "$T/h/$1.sh"; }

# settings con matcher vacío, «*», alternativa y otro evento.
settings_fixture() {
    cat > "$T/proj/.claude/settings.json" <<EOF
{"hooks":{
 "PreToolUse":[
  {"matcher":"Bash","hooks":[{"type":"command","command":"bash $T/h/a.sh"},{"type":"command","command":"bash $T/h/b.sh"}]},
  {"matcher":"Edit|Write","hooks":[{"type":"command","command":"bash $T/h/a.sh"}]},
  {"matcher":"","hooks":[{"type":"command","command":"bash $T/h/c.sh"}]},
  {"matcher":"Bas","hooks":[{"type":"command","command":"bash $T/h/a.sh"}]}
 ],
 "PostToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"bash $T/h/a.sh"}]}],
 "UserPromptSubmit":[{"hooks":[{"type":"command","command":"x"},{"type":"prompt","prompt":"y"}]}]
}}
EOF
}

@test "A1: recuentos por evento y por herramienta con fullmatch del matcher" {
    settings_fixture
    run bash "$BENCH" counts --settings "$T/proj/.claude/settings.json"
    [ "$status" -eq 0 ]
    run python3 -c "
import json,sys; d=json.loads(sys.argv[1])
assert d['events']['PreToolUse']==5, d
assert d['events']['UserPromptSubmit']==2, d
assert d['total']==8, d
# Bash: grupo Bash (2) + vacío (1); «Bas» no casa entero
assert d['per_tool']['Bash']=={'PreToolUse':3,'PostToolUse':1}, d
assert d['per_tool']['Edit']=={'PreToolUse':2,'PostToolUse':1}, d
assert d['per_tool']['Read']=={'PreToolUse':1,'PostToolUse':1}, d
" "$output"
    [ "$status" -eq 0 ]
}

@test "D4: la entrada varía en cada vuelta (repeat-tool-guard no bloquea la tercera)" {
    mkhook a 'cat >> "$LOGDIR/inputs.txt"; echo >> "$LOGDIR/inputs.txt"'
    mkhook b 'exit 0'; mkhook c 'exit 0'
    settings_fixture
    LOGDIR="$T/out" run bash "$BENCH" run --settings "$T/proj/.claude/settings.json" \
        --project-dir "$T/proj" --tool Bash --rounds 3 --mode serial --json
    [ "$status" -eq 0 ]
    # a.sh corre 1 vez por vuelta en Bash: 3 líneas, 3 distintas
    [ "$(grep -c . "$T/out/inputs.txt")" -eq 3 ]
    [ "$(sort -u "$T/out/inputs.txt" | grep -c .)" -eq 3 ]
    grep -q '"tool_name": *"Bash"' "$T/out/inputs.txt"
}

@test "D4: HOME aislado y CLAUDE_PROJECT_DIR del proyecto medido" {
    mkhook a 'printf "%s|%s\n" "$HOME" "$CLAUDE_PROJECT_DIR" >> "$LOGDIR/env.txt"'
    mkhook b 'exit 0'; mkhook c 'exit 0'
    settings_fixture
    LOGDIR="$T/out" run bash "$BENCH" run --settings "$T/proj/.claude/settings.json" \
        --project-dir "$T/proj" --tool Bash --rounds 1 --mode serial --json
    [ "$status" -eq 0 ]
    h="$(cut -d'|' -f1 "$T/out/env.txt")"; p="$(cut -d'|' -f2 "$T/out/env.txt")"
    [ -n "$h" ]; [ "$h" != "$HOME" ]
    [ "$p" = "$T/proj" ]
    # el HOME aislado se borra al terminar
    [ ! -d "$h" ]
}

@test "D4: CPU es user+sys de los hijos, no tiempo de pared" {
    mkhook a 'sleep 0.3'
    mkhook b 'exit 0'; mkhook c 'exit 0'
    settings_fixture
    run bash "$BENCH" run --settings "$T/proj/.claude/settings.json" \
        --project-dir "$T/proj" --tool Bash --rounds 2 --mode serial --json
    [ "$status" -eq 0 ]
    run python3 -c "
import json,sys; d=json.loads(sys.argv[1])['serial']
assert d['wall_p95_ms']>=300, d
assert d['cpu_mean_ms']<150, d
assert len(d['wall_ms'])==2 and len(d['cpu_ms'])==2, d
" "$output"
    [ "$status" -eq 0 ]
}

@test "D4: CPU de un hook que calcula aparece en la medida" {
    mkhook a 'python3 -c "sum(i*i for i in range(3000000))"'
    mkhook b 'exit 0'; mkhook c 'exit 0'
    settings_fixture
    run bash "$BENCH" run --settings "$T/proj/.claude/settings.json" \
        --project-dir "$T/proj" --tool Bash --rounds 1 --mode serial --json
    [ "$status" -eq 0 ]
    run python3 -c "
import json,sys; d=json.loads(sys.argv[1])['serial']
assert d['cpu_mean_ms']>=100, d
" "$output"
    [ "$status" -eq 0 ]
}

@test "A3: en paralelo la pared es menor que en serie con tres hooks que esperan" {
    mkhook a 'sleep 0.25'; mkhook b 'sleep 0.25'; mkhook c 'sleep 0.25'
    settings_fixture
    run bash "$BENCH" run --settings "$T/proj/.claude/settings.json" \
        --project-dir "$T/proj" --tool Bash --rounds 1 --mode both --json
    [ "$status" -eq 0 ]
    run python3 -c "
import json,sys; d=json.loads(sys.argv[1])
assert d['serial']['wall_p95_ms']>=750, d
assert d['parallel']['wall_p95_ms']<600, d
assert d['hooks']==3, d
" "$output"
    [ "$status" -eq 0 ]
}

@test "run: settings ausente falla cerrado (exit 2)" {
    run bash "$BENCH" run --settings "$T/nada.json" --project-dir "$T/proj" --tool Bash --rounds 1
    [ "$status" -eq 2 ]
    [[ "$output" == *"settings"* ]]
}

# ── check: presupuesto leído de fichero ───────────────────────────────────
budget() {
    cat > "$T/b.json" <<'EOF'
{"wall_p95_ms_max":150,"parallel_baseline_wall_ms":150,"parallel_regression_max":0.10,
 "serial_baseline_cpu_ms":730,"cpu_reduction_min":0.50}
EOF
}
results() { # $1 = lista de pared, $2 = cpu medio
    printf '{"tool":"Bash","dispatcher":{"wall_ms":%s,"cpu_ms":[%s],"cpu_mean_ms":%s}}\n' "$1" "$2" "$2" > "$T/r.json"
}

@test "check: dentro de presupuesto -> 0" {
    budget; results "[100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,400]" 300
    run bash "$BENCH" check --budget "$T/b.json" --results "$T/r.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"PASA"* ]]
}

@test "check: p95 por rango más cercano; dos colas de 400 ms en 20 rompen 150 ms" {
    budget; results "[100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,400,400]" 300
    run bash "$BENCH" check --budget "$T/b.json" --results "$T/r.json"
    [ "$status" -eq 1 ]
    [[ "$output" == *"wall_p95"* ]]
}

@test "check: p95 por rango más cercano; dos colas de 400 ms en 40 caben en el 5 %" {
    budget
    w="$(python3 -c 'print([100]*38+[400,400])')"
    results "$w" 300
    run bash "$BENCH" check --budget "$T/b.json" --results "$T/r.json"
    [ "$status" -eq 0 ]
}

@test "check: pared peor que la línea base en paralelo en más de un 10 % -> 1" {
    cat > "$T/b.json" <<'EOF'
{"wall_p95_ms_max":150,"parallel_baseline_wall_ms":100,"parallel_regression_max":0.10,
 "serial_baseline_cpu_ms":730,"cpu_reduction_min":0.50}
EOF
    results "[120]" 300
    run bash "$BENCH" check --budget "$T/b.json" --results "$T/r.json"
    [ "$status" -eq 1 ]
    [[ "$output" == *"regresión"* ]]
}

@test "check: CPU sin bajar un 50 % frente a la serie -> 1" {
    budget; results "[100]" 400
    run bash "$BENCH" check --budget "$T/b.json" --results "$T/r.json"
    [ "$status" -eq 1 ]
    [[ "$output" == *"cpu"* ]]
}

@test "check: presupuesto ausente, ilegible o incompleto falla cerrado (exit 2)" {
    results "[100]" 300
    run bash "$BENCH" check --budget "$T/no.json" --results "$T/r.json"
    [ "$status" -eq 2 ]
    printf '{no json' > "$T/b.json"
    run bash "$BENCH" check --budget "$T/b.json" --results "$T/r.json"
    [ "$status" -eq 2 ]
    printf '{"wall_p95_ms_max":150}' > "$T/b.json"
    run bash "$BENCH" check --budget "$T/b.json" --results "$T/r.json"
    [ "$status" -eq 2 ]
}

@test "check: resultados sin muestras de pared fallan cerrado (exit 2)" {
    budget
    printf '{"tool":"Bash","dispatcher":{"wall_ms":[],"cpu_ms":[],"cpu_mean_ms":1}}' > "$T/r.json"
    run bash "$BENCH" check --budget "$T/b.json" --results "$T/r.json"
    [ "$status" -eq 2 ]
}

@test "config/hook-call-budget.json lleva las cifras de D4 de la spec" {
    run python3 -c "
import json; b=json.load(open('$REPO/config/hook-call-budget.json'))
assert b['wall_p95_ms_max']==150
assert b['parallel_baseline_wall_ms']==150
assert b['parallel_regression_max']==0.10
assert b['serial_baseline_cpu_ms']==730
assert b['cpu_reduction_min']==0.50
"
    [ "$status" -eq 0 ]
}
