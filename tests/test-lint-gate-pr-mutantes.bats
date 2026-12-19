#!/usr/bin/env bats
# Ref: lecciones L7 (el gate ejecuta el código de la PR), L8 (detector que dice 0
# sin mirar) y L15 (tests que no discriminan). Auditoría de mutación de #1717.
# Ref: tests/lint_gate_codigo_pr.py · docs/evidence/mutacion/pr1708-1717-lints.md
# Solo fixtures propios en temporal: no lee .github/. Cada test mata al menos un
# mutante (Gnn) que la suite de #1717 dejaba vivo.

setup() {
  SRC_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LINT="$SRC_ROOT/tests/lint_gate_codigo_pr.py"
  W="$BATS_TEST_TMPDIR/wf"
  mkdir -p "$W"
}

lint() { run python3 "$LINT" --workflows "$W" "$@"; }

# job <evento(s) de on:> <cuerpo del paso run> : workflow mínimo con checkout por defecto
wf() {
  local file="$1" on="$2" run="$3"
  printf 'on: %s\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: actions/checkout@v4\n      - name: paso\n        run: %s\n' "$on" "$run" > "$W/$file"
}

@test "G01: on [pull_request, pull_request_target] con checkout por defecto sale 1" {
  wf ambos.yml '[pull_request, pull_request_target]' 'bash scripts/x.sh'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"ambos.yml:j:paso:scripts/x.sh"* ]]
}

@test "G02: if event_name != 'pull_request_target' no saca al job de pull_request" {
  cat > "$W/ne.yml" <<'EOF'
on: [pull_request, pull_request_target]
jobs:
  j:
    if: github.event_name != 'pull_request_target'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/x.sh
EOF
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"ne.yml:j:#2:scripts/x.sh"* ]]
  [[ "$output" == *"jobs fuera de PR: 0"* ]]
}

@test "G02b: if != 'pull_request' en pull_request_target con checkout de la cabeza sale 1" {
  cat > "$W/ne2.yml" <<'EOF'
on: [pull_request, pull_request_target]
jobs:
  j:
    if: github.event_name != 'pull_request'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ github.event.pull_request.head.sha }}
      - run: bash scripts/x.sh
EOF
  lint
  [ "$status" -eq 1 ]
}

@test "G02c: if != 'pull_request' en pull_request_target con checkout por defecto (base) sale 0" {
  cat > "$W/ne3.yml" <<'EOF'
on: [pull_request, pull_request_target]
jobs:
  j:
    if: github.event_name != 'pull_request'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/x.sh
EOF
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"jobs analizados: 1"* ]]
}

@test "G02d: if != 'pull_request' en workflow solo de pull_request deja el job fuera" {
  cat > "$W/ne4.yml" <<'EOF'
on: pull_request
jobs:
  j:
    if: github.event_name != 'pull_request'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/x.sh
EOF
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"jobs fuera de PR: 1"* ]]
}

@test "G04/G05: comentarios en run: | no ocultan las órdenes siguientes ni las de su línea" {
  cat > "$W/coment.yml" <<'EOF'
on: pull_request
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: |
          # prepara
          bash scripts/a.sh
          bash scripts/b.sh  # con comentario al final
          # bash scripts/c.sh
EOF
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *":scripts/a.sh"* && "$output" == *":scripts/b.sh"* ]]
  [[ "$output" != *":scripts/c.sh"* ]]
  [[ "$output" == *"hallazgos: 2"* ]]
}

@test "G03: bash scripts/… en la tercera línea de run: | se detecta" {
  cat > "$W/multi.yml" <<'EOF'
on: pull_request
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: |
          set -e
          echo uno
          bash scripts/tercera.sh
EOF
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *":scripts/tercera.sh"* ]]
}

@test "G07: git show de la cabeza o origin/head_ref no cuentan como carga de la base" {
  wf head.yml pull_request '"git show \"$HEAD_SHA:scripts/x.sh\" > /dev/null; bash scripts/x.sh"'
  lint
  [ "$status" -eq 1 ]
  wf head.yml pull_request '"git show origin/${{ github.head_ref }}:scripts/x.sh; bash scripts/x.sh"'
  lint
  [ "$status" -eq 1 ]
}

@test "G32: cargar de la base scripts/x.sh.bak no blanquea scripts/x.sh" {
  wf pref.yml pull_request '"git show \"$BASE_SHA:scripts/x.sh.bak\" > /dev/null; bash scripts/x.sh"'
  lint
  [ "$status" -eq 1 ]
  wf pref.yml pull_request '"git show origin/${{ github.base_ref }}:scripts/x.sh.bak; bash scripts/x.sh"'
  lint
  [ "$status" -eq 1 ]
  wf pref.yml pull_request '"git show \"$BASE_SHA:scripts/x.sh\" > scripts/x.sh; bash scripts/x.sh"'
  lint
  [ "$status" -eq 0 ]
}

@test "G08: cargar un guion de la base no blanquea otro guion del checkout en el mismo paso" {
  cat > "$W/mezcla.yml" <<'EOF'
on: pull_request
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: mezcla
        run: |
          git show "$BASE_SHA:scripts/scan.sh" > scripts/scan.sh
          bash scripts/scan.sh
          bash scripts/otro.sh
EOF
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"mezcla.yml:j:mezcla:scripts/otro.sh"* ]]
  [[ "$output" != *"mezcla:scripts/scan.sh"* ]]
}

@test "G09: todos los jobs se analizan, no solo el primero" {
  cat > "$W/jobs.yml" <<'EOF'
on: pull_request
jobs:
  limpio:
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
  sucio:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/x.sh
EOF
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"jobs.yml:sucio:#2:scripts/x.sh"* ]]
  [[ "$output" == *"jobs analizados: 2"* ]]
}

@test "G11/G12: job requerido sin name: y protección de rama con contexts de cadenas" {
  wf req.yml pull_request 'bash scripts/x.sh'
  printf '{"required_status_checks":{"strict":true,"contexts":["j"]}}' > "$BATS_TEST_TMPDIR/rules.json"
  lint --emit-baseline --rules "$BATS_TEST_TMPDIR/rules.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'req.yml\tj\tpaso\tscripts/x.sh\tsi'* ]]
}

@test "G13/G14: job con if: event_name == 'pull_request' o always() se analiza" {
  cat > "$W/conif.yml" <<'EOF'
on: [pull_request, push]
jobs:
  a:
    if: github.event_name == 'pull_request'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/a.sh
  b:
    if: always()
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/b.sh
EOF
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"conif.yml:a:#2:scripts/a.sh"* && "$output" == *"conif.yml:b:#2:scripts/b.sh"* ]]
  [[ "$output" == *"jobs fuera de PR: 0"* ]]
}

@test "G30: paso con if: always() se analiza" {
  cat > "$W/pasoif.yml" <<'EOF'
on: pull_request
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - if: always()
        run: bash scripts/x.sh
EOF
  lint
  [ "$status" -eq 1 ]
}

@test "G16/G17/G18/G19: forma ilegible sale 2 (raíz lista, sin on:, steps no lista, with: no mapa)" {
  printf -- '- a\n- b\n' > "$W/lista.yml"
  lint; [ "$status" -eq 2 ]; [[ "$output" == *"lista.yml"* ]]
  printf 'jobs:\n  j:\n    steps: []\n' > "$W/lista.yml"
  lint; [ "$status" -eq 2 ]
  printf 'on: pull_request\njobs:\n  j:\n    steps: "bash scripts/x.sh"\n' > "$W/lista.yml"
  lint; [ "$status" -eq 2 ]
  printf 'on: pull_request\njobs:\n  j:\n    steps:\n      - uses: actions/checkout@v4\n        with: "x"\n' > "$W/lista.yml"
  lint; [ "$status" -eq 2 ]
}

@test "G20: workflow .yaml se analiza" {
  wf otro.yaml pull_request 'bash scripts/x.sh'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"otro.yaml:j:paso:scripts/x.sh"* ]]
}

@test "G21: checkout con path: . o ./ deja la PR en la raíz" {
  for p in . ./; do
    printf 'on: pull_request\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: actions/checkout@v4\n        with:\n          path: %s\n      - run: bash scripts/x.sh\n' "$p" > "$W/path.yml"
    lint
    [ "$status" -eq 1 ]
  done
}

@test "G22/G23: ref desconocida cuenta como PR; el último checkout de la raíz manda" {
  cat > "$W/refs.yml" <<'EOF'
on: pull_request_target
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ inputs.sha }}
      - run: bash scripts/a.sh
  b:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ github.event.pull_request.base.sha }}
      - uses: actions/checkout@v4
        with:
          ref: ${{ github.event.pull_request.head.sha }}
      - run: bash scripts/b.sh
EOF
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"refs.yml:a:#2:scripts/a.sh"* && "$output" == *"refs.yml:b:#3:scripts/b.sh"* ]]
}

@test "G24..G29: más formas de invocar (flags, source, ., comillas, \$( ), \${GITHUB_WORKSPACE}, python)" {
  cat > "$W/formas.yml" <<'EOF'
on: pull_request
jobs:
  j:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash -e scripts/f1.sh
      - run: source scripts/f2.sh
      - run: . scripts/f3.sh
      - run: bash "scripts/f4.sh"
      - run: out=$(bash scripts/f5.sh)
      - run: '"${GITHUB_WORKSPACE}/scripts/f6.sh"'
      - run: python scripts/f7.py
      - run: true;sh scripts/f8.sh
EOF
  lint
  [ "$status" -eq 1 ]
  for s in f1.sh f2.sh f3.sh f4.sh f5.sh f6.sh f7.py f8.sh; do
    [[ "$output" == *"formas.yml:j:"*":scripts/$s"* ]]
  done
  [[ "$output" == *"hallazgos: 8"* ]]
}

@test "G31: la lista base casa por paso: el mismo guion en otro paso es NUEVO" {
  cat > "$W/b.yml" <<'EOF'
on: pull_request
jobs:
  gate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: A
        run: bash scripts/x.sh
      - name: B
        run: bash scripts/x.sh
EOF
  printf 'workflow\tjob\tpaso\tguion\tobligatorio\nb.yml\tgate\tA\tscripts/x.sh\tno\n' > "$BATS_TEST_TMPDIR/b.tsv"
  lint --baseline "$BATS_TEST_TMPDIR/b.tsv"
  [ "$status" -eq 1 ]
  [[ "$output" == *"NUEVO b.yml:gate:B:scripts/x.sh"* ]]
  [[ "$output" == *"base  b.yml:gate:A:scripts/x.sh"* ]]
}
