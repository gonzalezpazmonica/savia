#!/usr/bin/env bats
# Auditoría de mutación de #1644 (c468f0ae5, check_coherence falla cerrado) y de
# report_unverified_gates (#1675, SE-468 AC5) en scripts/validate-ci-local.sh.
# Cada test mata un superviviente de las suites de la PR:
#   C13 BLOCK sin distinguir mayúsculas · C14/C15 «última línea» del mensaje de error
#   C18 cualquier WARN cuenta como advisory · C21 rc ≠ 0 antes que BLOCK (pierde puertas)
#   A04 comentarios · A05 líneas vacías · A06 cabecera con registro vacío
# Ref: docs/evidence/mutacion/pr1644-ci-coherencia.md
# Banco: el de tests/test-validate-ci-local-coherence.bats (CLI real en un repo temporal,
# coherence-gates.sh sustituido; las demás puertas sanas).
set -uo pipefail

SCRIPT="scripts/validate-ci-local.sh"

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d "$BATS_TEST_TMPDIR/ci-coh-mut.XXXXXX")"
  FIXTURE="$T/repo"
  mkdir -p "$FIXTURE/scripts/lib" "$FIXTURE/.claude/hooks/lib" "$T/no-lockfiles"
  cp "$REPO_ROOT/$SCRIPT" "$FIXTURE/$SCRIPT"
  cp "$REPO_ROOT/scripts/lib/mock-env.sh" "$FIXTURE/scripts/lib/"

  source "$FIXTURE/scripts/lib/mock-env.sh"
  git_env_clean --isolate-config
  git -C "$FIXTURE" init -q -b agent/coherence-tests
  git -C "$FIXTURE" commit -q --allow-empty -m fixture

  printf '{}\n' > "$FIXTURE/.claude/settings.json"
  printf '# Changelog\n\n## [1.0.0]\n' > "$FIXTURE/CHANGELOG.md"
  touch "$FIXTURE/LICENSE" "$FIXTURE/README.md" "$FIXTURE/CONTRIBUTING.md" \
    "$FIXTURE/CODE_OF_CONDUCT.md" "$FIXTURE/SECURITY.md"
  printf 'raise SystemExit(0)\n' > "$FIXTURE/scripts/validate-agent-catalog.py"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$FIXTURE/.claude/hooks/lib/gate-result.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$FIXTURE/scripts/vaults-freshness.sh"
  cat > "$FIXTURE/scripts/coherence-gates.sh" <<'SH'
#!/usr/bin/env bash
cat "$COHERENCE_STDOUT"
exit "$COHERENCE_EXIT"
SH
  export COHERENCE_STDOUT="$T/stdout" COHERENCE_EXIT=0
  : > "$COHERENCE_STDOUT"
  export BATS_VERSION
  export SAVIA_FRESH_CHECKS_FOR_TESTS='fixture|true|sin regeneración'
  export SAVIA_LOCK_DIRS_FOR_TESTS="$T/no-lockfiles" SAVIA_AUTHORITY_REPORT=off
  cd "$FIXTURE"
}

teardown() {
  rm -rf "$T"
}

run_validation() {
  run bash "$FIXTURE/$SCRIPT" "$@"
}

assert_coherence_result() {
  local label="$1"
  [ "$(grep -cE '^[[:space:]]*(OK|FAIL|WARN) Coherence([[:space:]:]|$)' <<< "$output")" -eq 1 ]
  grep -qE "^[[:space:]]*$label Coherence([[:space:]:]|$)" <<< "$output"
}

fail_line() { grep -E '^[[:space:]]*FAIL Coherence([[:space:]:]|$)' <<< "$output"; }

# Registro de gates no verificados propio, con el informe activado (on por defecto).
with_registry() {
  export SAVIA_UNVERIFIED_GATES_FOR_TESTS="$T/registry.tsv"
  unset SAVIA_AUTHORITY_REPORT
  printf "$1" > "$SAVIA_UNVERIFIED_GATES_FOR_TESTS"
}

@test "C13: 'block' en minúsculas (al inicio o junto a coherence) no bloquea" {
  # La salida real trae al menos una línea `PASS coherence/<gate>`; sin ella Coherence falla cerrado (#1809).
  printf 'PASS coherence/fixture\nblocklist de dependencias actualizada\nnota: block coherence pendiente de revisar\n' > "$COHERENCE_STDOUT"
  run_validation --quick
  [ "$status" -eq 0 ]
  assert_coherence_result OK
}

@test "C14: con exit ≠ 0 el mensaje cita la última línea, no la primera" {
  printf 'primera línea de contexto\nlínea final del error\n' > "$COHERENCE_STDOUT"
  COHERENCE_EXIT=2
  run_validation --quick
  [ "$status" -ne 0 ]
  assert_coherence_result FAIL
  [[ "$(fail_line)" == *"(última línea: línea final del error)"* ]]
}

@test "C15: una última línea solo de espacios no sustituye a la última con texto" {
  printf 'texto del error\n   \n' > "$COHERENCE_STDOUT"
  COHERENCE_EXIT=3
  run_validation --quick
  [ "$status" -ne 0 ]
  assert_coherence_result FAIL
  [[ "$(fail_line)" == *"(última línea: texto del error)"* ]]
}

@test "C18: la palabra WARN sin 'WARN coherence' no convierte un PASS en advisory" {
  printf 'PASS coherence/entropy: sin WARN pendientes\n' > "$COHERENCE_STDOUT"
  run_validation --quick
  [ "$status" -eq 0 ]
  assert_coherence_result OK
}

@test "C21: formato real (BLOCK + resumen + exit 1) nombra todas las puertas bloqueantes" {
  printf 'BLOCK coherence/entropy: a\nBLOCK coherence/debt-budget: b\n-- coherence gates: BLOCK (L4 graduado, SE-387 A1)\n' > "$COHERENCE_STDOUT"
  COHERENCE_EXIT=1
  run_validation --quick
  [ "$status" -ne 0 ]
  assert_coherence_result FAIL
  [[ "$(fail_line)" == *"coherence/entropy: a"* ]]
  [[ "$(fail_line)" == *"coherence/debt-budget: b"* ]]
}

@test "A04: las líneas de comentario del registro no se listan como gates" {
  with_registry '# cabecera del registro\n# Columnas (TAB): wf\tnombre\tspec\tmotivo\n.github/workflows/x.yaml\tGate X\tSE-1\tmotivo x\n'
  run_validation --quick
  [[ "$output" == *"    Gate X (.github/workflows/x.yaml, SE-1): motivo x"* ]]
  [[ "$output" != *"cabecera del registro"* ]]
  [[ "$output" != *"Columnas (TAB)"* ]]
}

@test "A05: una línea vacía del registro no produce una entrada vacía" {
  with_registry '.github/workflows/x.yaml\tGate X\tSE-1\tmotivo x\n\n.github/workflows/y.yaml\tGate Y\tSE-2\tmotivo y\n'
  run_validation --quick
  [[ "$output" == *"Gate X ("* ]]
  [[ "$output" == *"Gate Y ("* ]]
  [[ "$output" != *" (, ): "* ]]
}

@test "A06: un registro solo con comentarios no imprime la cabecera del informe" {
  with_registry '# sin entradas todavía\n'
  run_validation --quick
  [[ "$output" != *"Gates sin cobertura del detector de vacuidad"* ]]
}

@test "A07: una última fila del registro sin salto de línea final no se pierde" {
  with_registry '.github/workflows/x.yaml\tGate X\tSE-1\tmotivo x\n.github/workflows/y.yaml\tGate Y\tSE-2\tmotivo y'
  [ -n "$(tail -c 1 "$SAVIA_UNVERIFIED_GATES_FOR_TESTS")" ]
  run_validation --quick
  [[ "$output" == *"    Gate X (.github/workflows/x.yaml, SE-1): motivo x"* ]]
  [[ "$output" == *"    Gate Y (.github/workflows/y.yaml, SE-2): motivo y"* ]]
}
