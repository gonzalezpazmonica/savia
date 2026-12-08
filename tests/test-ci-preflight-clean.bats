#!/usr/bin/env bats
# Tests for scripts/ci-preflight-clean.sh (G21): reproduce en árbol limpio las suites BATS
# que CI ejecutaría, con el entorno leído del workflow.
# Quality gate: SPEC-055 (audit score >=80)

REAL_ROOT="$BATS_TEST_DIRNAME/.."

setup() {
  command -v bats >/dev/null || skip "bats no disponible"
  python3 -c 'import yaml' 2>/dev/null || skip "PyYAML no disponible"
  REPO="$BATS_TEST_TMPDIR/repo"
  export PREFLIGHT_TMPDIR="$BATS_TEST_TMPDIR/wt"
  export PREFLIGHT_LOG="$BATS_TEST_TMPDIR/preflight.log"
  mkdir -p "$PREFLIGHT_TMPDIR" "$REPO/scripts" "$REPO/tests/bats" "$REPO/tests/hooks" \
           "$REPO/.claude/hooks" "$REPO/.github/workflows" "$REPO/docs"
  cp "$REAL_ROOT/scripts/ci-preflight-clean.sh" "$REAL_ROOT/scripts/ci-preflight-clean.py" \
     "$REAL_ROOT/scripts/ci-select-bats.sh" "$REPO/scripts/"
  mkdir -p "$REPO/scripts/lib"
  cp "$REAL_ROOT/scripts/lib/path-contain.sh" "$REAL_ROOT/scripts/lib/safe_rmtree.py" "$REPO/scripts/lib/"
  cat > "$REPO/.github/workflows/ci.yml" <<'EOF'
name: CI
jobs:
  bats-tests:
    runs-on: ubuntu-latest
    steps:
      - name: Paridad estricta
        env:
          SAVIA_REQUIRE_TS: "1"
        run: bats tests/hooks/test-parity.bats
      - name: Select
        env:
          SAVIA_BATS_FULL_THRESHOLD_PCT: 50
        run: bash scripts/ci-select-bats.sh --base origin/main
EOF
  printf '%s\n' '{"version":1,"total_tests":10,"core_tests":[],"mappings":{".claude/hooks/foo.sh":["test-foo.bats"]},"dir_rules":{}}' \
    > "$REPO/tests/bats/.deps.json"
  printf '%s\n' '#!/usr/bin/env bats' '@test "foo" { [ -f .claude/hooks/foo.sh ]; }' > "$REPO/tests/bats/test-foo.bats"
  printf '%s\n' '#!/usr/bin/env bats' \
    '@test "parity" { [ "$SAVIA_REQUIRE_TS" = "1" ] || skip "sin entorno"; [ -f .claude/hooks/foo.sh ]; }' \
    > "$REPO/tests/hooks/test-parity.bats"
  echo 'echo v1' > "$REPO/.claude/hooks/foo.sh"
  echo base > "$REPO/docs/a.md"
  cd "$REPO"
  git init -q -b main
  git config user.email t@example.com; git config user.name t
  git add -A; git commit -q -m base
  git update-ref refs/remotes/origin/main HEAD
  git checkout -q -b feature
}

run_pf() { run bash scripts/ci-preflight-clean.sh; }

@test "diff que toca un hook: selecciona y ejecuta su suite" {
  echo 'echo v2' > .claude/hooks/foo.sh
  git commit -qam hook
  run_pf
  [ "$status" -eq 0 ]
  [[ "$output" == PASS:*"suite(s) en árbol limpio"* ]]
  grep -q "tests/bats/test-foo.bats" "$PREFLIGHT_LOG"
}

@test "suite afectada que falla: FAIL con su nombre" {
  echo 'echo v2' > .claude/hooks/foo.sh
  printf '%s\n' '#!/usr/bin/env bats' '@test "foo" { false; }' > tests/bats/test-foo.bats
  git add -A; git commit -qm hook-roto
  run_pf
  [[ "$output" == FAIL:*test-foo.bats* ]]
}

@test "suite con skip en un paso que CI exige: falla" {
  printf '%s\n' '#!/usr/bin/env bats' '@test "p" { skip "siempre"; }' > tests/hooks/test-parity.bats
  echo 'echo v2' > .claude/hooks/foo.sh
  git add -A; git commit -qm skip
  run_pf
  [[ "$output" == FAIL:*"skip donde CI lo exige como fallo"* ]]
}

@test "la paridad se ejecuta con el entorno del paso de CI (SAVIA_REQUIRE_TS=1)" {
  echo 'echo v2' > .claude/hooks/foo.sh
  git commit -qam hook
  run_pf
  grep -q "tests/hooks/test-parity.bats (rc=0)" "$PREFLIGHT_LOG"
  [[ "$output" != FAIL:* ]]
}

@test "diff solo de docs: no ejecuta BATS" {
  echo cambio >> docs/a.md
  git commit -qam docs
  run_pf
  [ "$output" = "PASS: diff solo de docs, sin BATS" ]
  ! grep -q "===" "$PREFLIGHT_LOG"
}

@test "árbol sucio: ejecuta el commit limpio, no los cambios sin commitear" {
  echo 'echo v2' > .claude/hooks/foo.sh
  git commit -qam hook
  rm .claude/hooks/foo.sh   # solo en el árbol de trabajo: la suite fallaría aquí
  run_pf
  [[ "$output" == PASS:* ]]
  grep -q "árbol sucio" "$PREFLIGHT_LOG"
}

@test "borra el árbol temporal al terminar" {
  echo 'echo v2' > .claude/hooks/foo.sh
  git commit -qam hook
  run_pf
  [ -z "$(ls -A "$PREFLIGHT_TMPDIR")" ]
  [ "$(git worktree list | wc -l)" -eq 1 ]
}

@test "versión de bats distinta de la de CI: WARN" {
  sed -i 's|^    steps:|    steps:\n      - name: bats\n        run: git clone --depth 1 --branch v0.0.1 https://example.com/bats-core.git x|' .github/workflows/ci.yml
  echo 'echo v2' > .claude/hooks/foo.sh
  git add -A; git commit -qm ver
  run_pf
  [[ "$output" == WARN:*"bats local"*"CI 0.0.1"* ]]
}

@test "el gate G21 está cableado en pr-plan.sh" {
  grep -q 'g21_clean_tree_bats' "$REAL_ROOT/scripts/pr-plan.sh"
  grep -q 'ci-preflight-clean.sh' "$REAL_ROOT/scripts/pr-plan-gates.sh"
}

# ── Revisión r1 (P1-1, P2-2, P2-4, P2-5, P2-6): tests escritos en rojo antes del arreglo ──

@test "diff solo de un .md mapeado en .deps.json: ejecuta la suite mapeada, no PASS de docs" {
  printf '%s\n' '{"version":1,"total_tests":10,"core_tests":[],"mappings":{"docs/a.md":["test-foo.bats"]},"dir_rules":{}}' \
    > tests/bats/.deps.json
  git add -A; git commit -qm deps
  git update-ref refs/remotes/origin/main HEAD
  echo cambio >> docs/a.md
  git commit -qam doc-mapeado
  run_pf
  [[ "$output" == PASS:*"suite(s) en árbol limpio"* ]]
  grep -q "tests/bats/test-foo.bats (rc=0)" "$PREFLIGHT_LOG"
}

@test "diff de .md mapeado cuya suite falla: FAIL, no PASS de docs" {
  printf '%s\n' '{"version":1,"total_tests":10,"core_tests":[],"mappings":{"docs/a.md":["test-foo.bats"]},"dir_rules":{}}' \
    > tests/bats/.deps.json
  printf '%s\n' '#!/usr/bin/env bats' '@test "foo" { false; }' > tests/bats/test-foo.bats
  git add -A; git commit -qm deps
  git update-ref refs/remotes/origin/main HEAD
  echo cambio >> docs/a.md
  git commit -qam doc-mapeado
  run_pf
  [[ "$output" == FAIL:*test-foo.bats* ]]
}

@test "el workflow se lee del commit candidato, no del árbol de trabajo sucio" {
  sed -i 's|^    steps:|    steps:\n      - name: bats\n        run: git clone --depth 1 --branch v0.0.1 https://example.com/bats-core.git x|' .github/workflows/ci.yml
  echo 'echo v2' > .claude/hooks/foo.sh
  git add -A; git commit -qm ver
  # el árbol de trabajo vuelve a un workflow sin versión fijada: no debe contar
  git show HEAD~1:.github/workflows/ci.yml > .github/workflows/ci.yml
  run_pf
  [[ "$output" == WARN:*"CI 0.0.1"* ]]
}

@test "valores de entorno del workflow con espacios y comodines llegan intactos a la suite" {
  sed -i 's|^          SAVIA_REQUIRE_TS: "1"|          SAVIA_REQUIRE_TS: "1"\n          FOO_MSG: "a  b *"|' .github/workflows/ci.yml
  printf '%s\n' '#!/usr/bin/env bats' \
    '@test "p" { [ "$FOO_MSG" = "a  b *" ]; }' > tests/hooks/test-parity.bats
  echo 'echo v2' > .claude/hooks/foo.sh
  git add -A; git commit -qm env
  run_pf
  [[ "$output" != FAIL:* ]]
  grep -q "tests/hooks/test-parity.bats (rc=0)" "$PREFLIGHT_LOG"
}

@test "deps se regenera después de derived.sh ensure, como en CI" {
  printf '%s\n' '#!/usr/bin/env bash' 'echo derived >> "$ORDER_FILE"' > scripts/derived.sh
  printf '%s\n' '#!/usr/bin/env bash' 'echo deps >> "$ORDER_FILE"' > scripts/ci-bats-deps.sh
  echo 'echo v2' > .claude/hooks/foo.sh
  git add -A; git commit -qm orden
  export ORDER_FILE="$BATS_TEST_TMPDIR/order"
  run_pf
  [ "$(paste -sd, "$ORDER_FILE")" = "derived,deps" ]
}

@test "G21 documenta cuál manda frente a G6 (árbol sucio vs limpio)" {
  grep -qE 'G6.*G21|G21.*G6' "$REAL_ROOT/scripts/pr-plan-gates.sh"
  grep -qiE 'manda|prevalece' "$REAL_ROOT/scripts/pr-plan-gates.sh"
}

@test "la salida del script documenta el límite de la detección de pasos estrictos" {
  grep -qi 'límite' "$REAL_ROOT/scripts/ci-preflight-clean.sh"
}

# ── Calidad del test (P1-2): seguridad del script y casos límite ──

@test "el script usa set -uo pipefail y el trap de cleanup" {
  grep -q 'set -uo pipefail' "$REAL_ROOT/scripts/ci-preflight-clean.sh"
  grep -q 'trap cleanup EXIT' "$REAL_ROOT/scripts/ci-preflight-clean.sh"
}

@test "cleanup borra el worktree también cuando la suite falla" {
  echo 'echo v2' > .claude/hooks/foo.sh
  printf '%s\n' '#!/usr/bin/env bats' '@test "foo" { false; }' > tests/bats/test-foo.bats
  git add -A; git commit -qm roto
  run_pf
  [[ "$output" == FAIL:* ]]
  [ -z "$(ls -A "$PREFLIGHT_TMPDIR")" ]
  [ "$(git worktree list | wc -l)" -eq 1 ]
}

@test "base inalcanzable (nonexistent ref): WARN sin ejecutar nada" {
  PREFLIGHT_BASE=origin/no-existe run bash scripts/ci-preflight-clean.sh
  [[ "$output" == WARN:*"inalcanzable"* ]]
  ! grep -q "===" "$PREFLIGHT_LOG"
}

@test "diff empty (sin cambios respecto a la base): PASS sin ejecutar suites" {
  run_pf
  [ "$output" = "PASS: sin cambios que reproducir" ]
  ! grep -q "===" "$PREFLIGHT_LOG"
}

@test "workflow nonexistent: WARN y no FAIL" {
  PREFLIGHT_WORKFLOW=.github/workflows/no-existe.yml run bash scripts/ci-preflight-clean.sh
  [ "$status" -eq 0 ]
  [[ "$output" == WARN:*"no encontrado"* ]]
}

@test "workflow malformado (error de lectura): WARN con motivo, nunca PASS" {
  echo 'echo v2' > .claude/hooks/foo.sh
  printf '%s\n' 'name: [roto' > .github/workflows/ci.yml
  git add -A; git commit -qm yml-roto
  run_pf
  [[ "$output" == WARN:*"no se pudo leer el workflow"* ]]
}

@test "timeout de suite: una suite colgada acaba en FAIL" {
  printf '%s\n' '#!/usr/bin/env bats' '@test "foo" { sleep 30; }' > tests/bats/test-foo.bats
  echo 'echo v2' > .claude/hooks/foo.sh
  git add -A; git commit -qm cuelga
  PREFLIGHT_SUITE_TIMEOUT=1 run bash scripts/ci-preflight-clean.sh
  [[ "$output" == FAIL:*test-foo.bats* ]]
  grep -q "test-foo.bats (rc=124)" "$PREFLIGHT_LOG"
}

@test "selector FULL en el umbral (boundary): WARN, ninguna suite ejecutada" {
  printf '%s\n' '{"version":1,"total_tests":1,"core_tests":[],"mappings":{".claude/hooks/foo.sh":["test-foo.bats"]},"dir_rules":{}}' \
    > tests/bats/.deps.json
  git add -A; git commit -qm deps
  git update-ref refs/remotes/origin/main HEAD
  echo 'echo v2' > .claude/hooks/foo.sh
  git commit -qam hook
  run_pf
  [[ "$output" == WARN:*"FULL"* ]]
  ! grep -q "tests/bats/test-foo.bats (rc" "$PREFLIGHT_LOG"
}

@test "ningún BATS afectado (zero suites): PASS" {
  mkdir -p scripts/otro
  echo x > scripts/otro/ajeno.txt
  git add -A; git commit -qm ajeno
  run_pf
  [[ "$output" == PASS:* ]]
  ! grep -q "===" "$PREFLIGHT_LOG"
}

@test "cmp_ver: versión de node mayor distinta de la de CI da WARN, null de python no compara" {
  sed -i 's|^    runs-on: ubuntu-latest|    runs-on: ubuntu-latest\n    steps_dummy: 1|' .github/workflows/ci.yml
  sed -i 's|^    steps:|    steps:\n      - uses: actions/setup-node@v4\n        with:\n          node-version: "1"|' .github/workflows/ci.yml
  echo 'echo v2' > .claude/hooks/foo.sh
  git add -A; git commit -qm node
  run_pf
  [[ "$output" == WARN:*"node local"*"CI 1"* ]]
  [[ "$output" != *"python local"* ]]
}

@test "add_suite: una suite listada y seleccionada se ejecuta una sola vez" {
  sed -i 's|run: bats tests/hooks/test-parity.bats|run: bats tests/hooks/test-parity.bats tests/bats/test-foo.bats|' .github/workflows/ci.yml
  echo 'echo v2' > .claude/hooks/foo.sh
  git add -A; git commit -qm dup
  run_pf
  [ "$(grep -c '^=== tests/bats/test-foo.bats' "$PREFLIGHT_LOG")" -eq 1 ]
}

@test "note: el log se trunca en cada ejecución" {
  echo viejo > "$PREFLIGHT_LOG"
  echo 'echo v2' > .claude/hooks/foo.sh
  git commit -qam hook
  run_pf
  ! grep -q viejo "$PREFLIGHT_LOG"
}

@test "jget y to_env_array están definidos y el script no usa env sin comillas" {
  grep -q 'to_env_array()' "$REAL_ROOT/scripts/ci-preflight-clean.sh"
  grep -q 'jget()' "$REAL_ROOT/scripts/ci-preflight-clean.sh"
  ! grep -q 'env \$(echo' "$REAL_ROOT/scripts/ci-preflight-clean.sh"
}
