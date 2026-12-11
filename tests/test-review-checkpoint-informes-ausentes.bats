#!/usr/bin/env bats
# review-checkpoint.sh: informe ausente o ilegible no es «sin hallazgos».

SCRIPT="$BATS_TEST_DIRNAME/../scripts/review-checkpoint.sh"

_run_in() {  # $1 = dir de trabajo
  run bash -c "cd '$1' && REVIEW_CHECKPOINT_OUTPUT_DIR='$1/out' bash '$SCRIPT' --branch agent/x"
  [ "$status" -eq 0 ]
  PKG=$(ls "$1"/out/*.md | head -1)
}

@test "sin informes: el paquete se marca INCOMPLETO y no afirma 'No se encontraron'" {
  d="$BATS_TEST_TMPDIR/a"; mkdir -p "$d"; _run_in "$d"
  grep -q "INCOMPLETO" "$PKG"
  ! grep -q "No se encontraron hallazgos" "$PKG"
}

@test "informes ilegibles: INCOMPLETO, no 'sin hallazgos'" {
  d="$BATS_TEST_TMPDIR/b"; mkdir -p "$d/output"
  echo "no es json" > "$d/output/security-findings.json"
  echo "{roto" > "$d/output/court-review.json"
  _run_in "$d"
  grep -q "INCOMPLETO" "$PKG"
  ! grep -q "No se encontraron hallazgos" "$PKG"
}

@test "informes válidos sin hallazgos: sí se afirma que no hay" {
  d="$BATS_TEST_TMPDIR/c"; mkdir -p "$d/output"
  echo "[]" > "$d/output/security-findings.json"
  echo '{"findings":[]}' > "$d/output/court-review.json"
  _run_in "$d"
  grep -q "No se encontraron hallazgos de seguridad" "$PKG"
  ! grep -q "INCOMPLETO" "$PKG"
}
