#!/usr/bin/env bats
# Auditoría externa 2026-12-11: sin política legible el gate no puede abrirse (exit 0),
# y el informe de cierre no puede dar por verificado un log aportado por quien invoca.
set -uo pipefail

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  R="$(mktemp -d "$BATS_TEST_TMPDIR/cg.XXXXXX")"
  mkdir -p "$R/scripts"
  cp "$REPO_ROOT/scripts/coherence-gates.sh" "$R/scripts/"
}

@test "coherence-gates: sin política el script termina distinto de cero" {
  run bash "$R/scripts/coherence-gates.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"política inválida"* ]]
}

@test "coherence-gates: política sin los gates requeridos termina distinto de cero" {
  printf 'gates:\n  - id: entropy\n    status: WARN\n    calibration: calibrating\n' > "$R/scripts/coherence-gate-policy.yaml"
  run bash "$R/scripts/coherence-gates.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"política inválida"* && "$output" == *"negative-safety"* ]]
}

@test "coherence-gates: la política real declara todos los gates requeridos" {
  cp "$REPO_ROOT/scripts/coherence-gate-policy.yaml" "$R/scripts/"
  run bash "$R/scripts/coherence-gates.sh"
  [[ "$output" != *"política inválida"* ]]
}

@test "coherence-gates: ninguna variable sin llaves seguida de corchete (ShellCheck SC1087)" {
  # Sin depender de que shellcheck esté instalado: «$g[[:space:]]» es el error que puso el Gate 4 en rojo.
  run grep -nE '\$[A-Za-z_][A-Za-z0-9_]*\[' "$REPO_ROOT/scripts/coherence-gates.sh"
  [ "$status" -eq 1 ] || { echo "$output"; return 1; }
}

@test "closure-status: un log aportado se marca como evidencia no verificada" {
  mkdir -p "$R/output"
  cp "$REPO_ROOT/scripts/coherence-gate-policy.yaml" "$R/scripts/"
  printf 'PASS coherence/negative-safety\n' > "$R/log.txt"
  run python3 "$REPO_ROOT/scripts/coherence-closure-status.py" --root "$R" --gates-log "$R/log.txt" --out-dir "$R/output"
  [ "$status" -eq 0 ]
  grep -q '"evidence_verified": false' "$R/output/coherence-closure-status.json"
  grep -qi 'no verificada' "$R/output/coherence-closure-status.md"
}

@test "closure-status: con log aportado, los criterios que salen del log no dicen «sí» a secas" {
  mkdir -p "$R/output"
  cp "$REPO_ROOT/scripts/coherence-gate-policy.yaml" "$R/scripts/"
  printf 'PASS coherence/negative-safety\n' > "$R/log.txt"
  run python3 "$REPO_ROOT/scripts/coherence-closure-status.py" --root "$R" --gates-log "$R/log.txt" --out-dir "$R/output"
  [ "$status" -eq 0 ]
  # La fila de gates_l4_blocking nunca puede mostrar «| sí |» sin matiz cuando viene del log.
  ! grep -E '^\| gates_l4_blocking \| sí \|' "$R/output/coherence-closure-status.md"
  grep -E '^\| gates_l4_blocking \| (no|sí \(no verificado\)) \|' "$R/output/coherence-closure-status.md"
  # Los criterios de harness derivados del log, igual.
  ! grep -E '^\| f[234]_[a-z_]+ \| sí \|' "$R/output/coherence-closure-status.md"
}

@test "closure-status: con un log de harness en PASS, la columna Cumple sale como «sí (no verificado)»" {
  mkdir -p "$R/output"
  cp "$REPO_ROOT/scripts/coherence-gate-policy.yaml" "$R/scripts/"
  printf 'PASS coherence/closure-grounding-verify.sh: ok\n' > "$R/log.txt"
  run python3 "$REPO_ROOT/scripts/coherence-closure-status.py" --root "$R" --gates-log "$R/log.txt" --out-dir "$R/output"
  [ "$status" -eq 0 ]
  grep -E '^\| f2_grounding_fail_closed \| sí \(no verificado\) \|' "$R/output/coherence-closure-status.md"
  grep -q '"verified": false' "$R/output/coherence-closure-status.json"
}

@test "closure-status: sin log no hay aviso de log aportado ni evidence_verified espurio" {
  mkdir -p "$R/output"
  cp "$REPO_ROOT/scripts/coherence-gate-policy.yaml" "$R/scripts/"
  run python3 "$REPO_ROOT/scripts/coherence-closure-status.py" --root "$R" --out-dir "$R/output"
  [ "$status" -eq 0 ]
  ! grep -qi 'log aportado' "$R/output/coherence-closure-status.md"
}
