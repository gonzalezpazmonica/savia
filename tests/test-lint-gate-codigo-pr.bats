#!/usr/bin/env bats
# L7 — un gate de PR no debe ejecutar scripts/* del checkout de la propia PR (la PR rebajaría su gate).
# Prueba tests/lint_gate_codigo_pr.py con fixtures y contra los workflows reales y su lista base.
# Ref: docs/rules/domain/gate-result-contract.md · lección L7; patrón bueno en confidentiality-gate.yml y control-epoch.yml.
# Motivos de las entradas revisadas de la lista base: docs/evidence/lint-gate-codigo-pr-lista-base.md

SRC_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
LINT="$SRC_ROOT/tests/lint_gate_codigo_pr.py"
BASELINE="$SRC_ROOT/tests/baselines/lint-gate-codigo-pr.tsv"

setup() {
  W="$BATS_TEST_TMPDIR/wf"
  mkdir -p "$W"
  REAL_SUM=$(cat "$SRC_ROOT"/.github/workflows/*.y*ml | cksum)
}

teardown() {  # los tests copian workflows reales: ninguno puede modificar los originales
  [ "$(cat "$SRC_ROOT"/.github/workflows/*.y*ml | cksum)" = "$REAL_SUM" ]
}

lint() { run python3 "$LINT" --workflows "$W" "$@"; }

@test "bad step: bash scripts/x.sh en job de pull_request sale 1 (block) y lo nombra" {
  cat > "$W/malo.yml" <<'EOF'
name: malo
on: [pull_request]
jobs:
  gate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Corre el gate
        run: bash scripts/x.sh --check
EOF
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"malo.yml:gate:Corre el gate:scripts/x.sh"* ]]
  [[ "$output" == *"workflows analizados: 1"* ]]
  [[ "$output" == *"pasos analizados: 2"* ]]
}

@test "las cuatro formas de invocar desde el checkout se detectan" {
  cat > "$W/formas.yml" <<'EOF'
on:
  pull_request:
    branches: [main]
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: python3 scripts/a.py
      - run: ./scripts/b.sh
      - run: |
          echo hola
          "$GITHUB_WORKSPACE/scripts/c.sh" --x
      - run: bash scripts/d.sh
EOF
  lint
  [ "$status" -eq 1 ]
  for s in scripts/a.py scripts/b.sh scripts/c.sh scripts/d.sh; do
    [[ "$output" == *"formas.yml:j:"*":$s"* ]]
  done
}

# paso_run <líneas del run:> : job de pull_request con checkout de la PR y un paso «g»
paso_run() {
  { printf 'on: pull_request\njobs:\n  gate:\n    runs-on: ubuntu-latest\n    steps:\n'
    printf '      - uses: actions/checkout@v4\n      - name: g\n        run: |\n'
    printf '          %s\n' "$@"; } > "$W/paso.yml"
}

@test "cargar el guion de la base sobre su ruta antes de ejecutarlo sale 0" {
  paso_run 'set -euo pipefail' '# el de la base' 'git show "$BASE_SHA:scripts/scan.sh" > scripts/scan.sh' 'bash scripts/scan.sh --pr'
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"hallazgos: 0"* ]]
  paso_run 'git show origin/${{ github.base_ref }}:scripts/scan.sh > ./scripts/scan.sh' 'bash scripts/scan.sh'
  lint
  [ "$status" -eq 0 ]
}

@test "ejecutar la copia cargada de la base fuera del checkout sale 0" {
  paso_run 'git show "$BASE_SHA:scripts/scan.sh" > "$RUNNER_TEMP/scan.sh"' 'bash "$RUNNER_TEMP/scan.sh" --pr'
  lint
  [ "$status" -eq 0 ]
}

@test "traer el guion de la base y ejecutar el del checkout sale 1" {
  for carga in 'git show "$BASE_SHA:scripts/scan.sh" > "$RUNNER_TEMP/scan.sh"' \
               'git show origin/${{ github.base_ref }}:scripts/scan.sh > /tmp/s.sh' \
               'git show "$BASE_SHA:scripts/scan.sh" > /dev/null' \
               'git show "$BASE_SHA:scripts/scan.sh" > scripts/otra.sh'; do
    paso_run "$carga" 'bash scripts/scan.sh'
    lint
    [ "$status" -eq 1 ]
    [[ "$output" == *"paso.yml:gate:g:scripts/scan.sh"* ]]
  done
}

@test "una carga de la base posterior o condicionada no da el paso por seguro" {
  local show='git show "$BASE_SHA:scripts/scan.sh" > scripts/scan.sh'
  paso_run 'bash scripts/scan.sh' "$show"
  lint
  [ "$status" -eq 1 ]
  paso_run 'if false; then' "$show" 'fi' 'bash scripts/scan.sh'
  lint
  [ "$status" -eq 1 ]
  paso_run "false && $show" 'bash scripts/scan.sh'
  lint
  [ "$status" -eq 1 ]
}

@test "pull_request_target con checkout de la base sale 0" {
  cat > "$W/target.yml" <<'EOF'
on:
  pull_request_target:
    types: [opened, synchronize]
jobs:
  epoch:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ github.event.pull_request.base.sha }}
          persist-credentials: false
      - run: bash scripts/epoch.sh
EOF
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"workflows analizados: 1"* ]]
}

@test "bad checkout: pull_request_target con checkout de la cabeza de la PR sale 1" {
  cat > "$W/target-head.yml" <<'EOF'
on: pull_request_target
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ github.event.pull_request.head.sha }}
      - run: bash scripts/epoch.sh
EOF
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"target-head.yml:j:#2:scripts/epoch.sh"* ]]
}

@test "nonexistent checkout: job sin checkout no tiene código de la PR y no da hallazgo" {
  cat > "$W/nockout.yml" <<'EOF'
on: pull_request
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - run: bash scripts/x.sh
EOF
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"pasos analizados: 1"* ]]
}

@test "zero workflows de PR: workflow solo de push no se analiza ni cuenta" {
  cat > "$W/push.yml" <<'EOF'
on: [push]
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - run: bash scripts/x.sh
EOF
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"workflows analizados: 0"* ]]
}

@test "job limitado a schedule no corre en la PR y no da hallazgo" {
  cat > "$W/sched.yml" <<'EOF'
on: [pull_request, schedule]
jobs:
  full:
    if: github.event_name == 'schedule' || github.event_name == 'workflow_dispatch'
    runs-on: ubuntu-latest
    steps:
      - run: bash scripts/x.sh
EOF
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"jobs fuera de PR: 1"* ]]
}

@test "invalid YAML: workflow malformado sale 2 (fail closed)" {
  printf 'on: [pull_request\njobs:\n  j: {\n' > "$W/roto.yml"
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"roto.yml"* ]]
}

@test "invalid jobs: workflow con jobs que no es un mapa sale 2" {
  printf 'on: pull_request\njobs: [1, 2]\n' > "$W/raro.yml"
  lint
  [ "$status" -eq 2 ]
}

@test "empty dir: directorio sin workflows sale 2 (no dar 0 sin haber mirado)" {
  lint
  [ "$status" -eq 2 ]
}

@test "hallazgo presente en la lista base no hace fallar; uno nuevo sí" {
  cat > "$W/malo.yml" <<'EOF'
on: [pull_request]
jobs:
  gate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Corre el gate
        run: bash scripts/x.sh
EOF
  printf 'workflow\tjob\tpaso\tguion\tobligatorio\nmalo.yml\tgate\tCorre el gate\tscripts/x.sh\tdesconocido\n' > "$BATS_TEST_TMPDIR/b.tsv"
  lint --baseline "$BATS_TEST_TMPDIR/b.tsv"
  [ "$status" -eq 0 ]
  printf '      - run: bash scripts/y.sh\n' >> "$W/malo.yml"
  lint --baseline "$BATS_TEST_TMPDIR/b.tsv"
  [ "$status" -eq 1 ]
  [[ "$output" == *"NUEVO"*"scripts/y.sh"* ]]
}

@test "--emit-baseline marca obligatorio según el fichero de reglas, o desconocido sin él" {
  cat > "$W/malo.yml" <<'EOF'
on: [pull_request]
jobs:
  gate:
    name: Mi Gate
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/x.sh
  otro:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/z.sh
EOF
  lint --emit-baseline
  [ "$status" -eq 0 ]
  [[ "$output" == *$'malo.yml\tgate\t#2\tscripts/x.sh\tdesconocido'* ]]
  printf '{"rules":[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"Mi Gate"}]}}]}' > "$BATS_TEST_TMPDIR/rules.json"
  lint --emit-baseline --rules "$BATS_TEST_TMPDIR/rules.json"
  [[ "$output" == *$'malo.yml\tgate\t#2\tscripts/x.sh\tsi'* ]]
  [[ "$output" == *$'malo.yml\totro\t#2\tscripts/z.sh\tno'* ]]
}

@test "lista base: las líneas «#» son causas; una entrada comentada no congela nada" {
  cat > "$W/malo.yml" <<'EOF'
on: [pull_request]
jobs:
  gate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Corre el gate
        run: bash scripts/x.sh
EOF
  local b="$BATS_TEST_TMPDIR/b.tsv" fila=$'malo.yml\tgate\tCorre el gate\tscripts/x.sh\tdesconocido'
  printf 'workflow\tjob\tpaso\tguion\tobligatorio\n# causa: piloto\n%s\n' "$fila" > "$b"
  lint --baseline "$b"
  [ "$status" -eq 0 ]
  printf 'workflow\tjob\tpaso\tguion\tobligatorio\n# %s\n' "$fila" > "$b"
  lint --baseline "$b"
  [ "$status" -eq 1 ]
  [[ "$output" == *"NUEVO"*"scripts/x.sh"* ]]
}

@test "repo real: los jobs congelados después del alta llevan causa en la lista base" {
  run awk -F'\t' '/^# causa:/ {causa=1; next}
    ($1=="bats-sombra.yml" || $1=="sonora-tests.yml" || $2=="browser-chromium" || $2=="dependency-audit") {
      n++; if (!causa) print "sin causa: " $1 ":" $2 ":" $4 }
    END { if (!n) print "ninguna entrada congelada" }' "$BASELINE"
  [ -z "$output" ]
}

@test "repo real: contra la lista base sale 0" {
  run python3 "$LINT" --workflows "$SRC_ROOT/.github/workflows" --baseline "$BASELINE"
  [ "$status" -eq 0 ]
}

@test "repo real: workflows analizados = workflows que se disparan con pull_request (L8)" {
  esperado=$(python3 - "$SRC_ROOT/.github/workflows" <<'PY'
import sys, pathlib, yaml
n = 0
for p in sorted(pathlib.Path(sys.argv[1]).glob("*.y*ml")):
    d = yaml.safe_load(p.read_text())
    on = d.get(True, d.get("on"))
    keys = [on] if isinstance(on, str) else list(on or [])
    n += any(k in ("pull_request", "pull_request_target") for k in keys)
print(n)
PY
)
  [ "$esperado" -gt 0 ]
  run python3 "$LINT" --workflows "$SRC_ROOT/.github/workflows" --baseline "$BASELINE"
  [[ "$output" == *"workflows analizados: $esperado"* ]]
}

@test "repo real: una copia de un workflow con run: bash scripts/x.sh hace salir 1" {
  cp "$SRC_ROOT"/.github/workflows/*.y*ml "$W/"
  python3 - "$W/savia-e2e.yml" <<'PY'
import sys, yaml
p = sys.argv[1]
d = yaml.safe_load(open(p))
job = next(iter(d["jobs"].values()))
job["steps"].append({"name": "intruso", "run": "bash scripts/x.sh"})
yaml.safe_dump(d, open(p, "w"), sort_keys=False)
PY
  run python3 "$LINT" --workflows "$W" --baseline "$BASELINE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"NUEVO"*"savia-e2e.yml:"*":intruso:scripts/x.sh"* ]]
}
