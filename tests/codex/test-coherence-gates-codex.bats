#!/usr/bin/env bats
# Pruebas adversariales cruzadas para los gates de coherencia.
# Ref: scripts/coherence-gates.sh, scripts/coherence-court.sh,
#      scripts/coherence-closure-status.py
# Strategy: casos negativos de política y score, procedencia de logs y
#           argumentos vacíos en interfaces públicas.

ROOT="${BATS_TEST_DIRNAME}/../.."
GATES="$ROOT/scripts/coherence-gates.sh"
COURT="$ROOT/scripts/coherence-court.sh"
CLOSURE="$ROOT/scripts/coherence-closure-status.py"

setup() {
  TMPDIR_TEST="$(mktemp -d "$BATS_TEST_TMPDIR/run.XXXXXX")"
}

teardown() {
  rm -rf "$TMPDIR_TEST"
}

prepare_gate_root() {
  local policy_kind="$1"
  mkdir -p "$TMPDIR_TEST/repo/scripts"
  cp "$GATES" "$TMPDIR_TEST/repo/scripts/coherence-gates.sh"
  case "$policy_kind" in
    absent) ;;
    empty) : > "$TMPDIR_TEST/repo/scripts/coherence-gate-policy.yaml" ;;
    unusable) mkdir "$TMPDIR_TEST/repo/scripts/coherence-gate-policy.yaml" ;;
    incomplete) printf '%s\n' '- id: negative-safety' > "$TMPDIR_TEST/repo/scripts/coherence-gate-policy.yaml" ;;
  esac
}

@test "bloquea la política ausente con error fail-closed" {
  prepare_gate_root absent
  run bash "$TMPDIR_TEST/repo/scripts/coherence-gates.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"política inválida"* ]]
}

@test "bloquea la política vacía con error fail-closed" {
  prepare_gate_root empty
  run bash "$TMPDIR_TEST/repo/scripts/coherence-gates.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"faltan gates"* ]]
}

@test "bloquea la ruta de política no utilizable con error fail-closed" {
  prepare_gate_root unusable
  run bash "$TMPDIR_TEST/repo/scripts/coherence-gates.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"faltan gates"* ]]
}

@test "bloquea la política incompleta aunque declare un gate válido" {
  prepare_gate_root incomplete
  run bash "$TMPDIR_TEST/repo/scripts/coherence-gates.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"faltan gates"* ]]
}

@test "score rechaza contadores omitidos" {
  run bash "$COURT" score 0 0 0
  [ "$status" -ne 0 ]
  [[ "$output" == *"requires four counters"* ]]
}

@test "score rechaza un contador no numérico" {
  run bash "$COURT" score x 0 0 0
  [ "$status" -ne 0 ]
  [[ "$output" != *"verdict=pass"* ]]
}

@test "score rechaza un contador negativo" {
  run bash "$COURT" score -1 0 0 0
  [ "$status" -ne 0 ]
  [[ "$output" != *"verdict=pass"* ]]
}

@test "score rechaza un contador duplicado adicional" {
  run bash "$COURT" score 0 0 0 0 0
  [ "$status" -ne 0 ]
  [[ "$output" != *"verdict=pass"* ]]
}

@test "score vacío no devuelve aprobado" {
  run bash "$COURT" score "" "" "" ""
  [ "$status" -ne 0 ]
  [[ "$output" != *"verdict=pass"* ]]
}

@test "un argumento vacío al final de score no devuelve aprobado" {
  run bash "$COURT" score 0 0 0 ""
  [ "$status" -ne 0 ]
  [[ "$output" != *"verdict=pass"* ]]
}

@test "gate sin puntuación no devuelve aprobado" {
  run bash "$COURT" gate ""
  [ "$status" -ne 0 ]
  [[ "$output" != *"PASS:"* ]]
}

@test "gate con umbral vacío no devuelve aprobado" {
  run bash "$COURT" gate 90 --threshold ""
  [ "$status" -ne 0 ]
  [[ "$output" != *"PASS:"* ]]
}

@test "el informe identifica como no verificado el log aportado a mano" {
  mkdir -p "$TMPDIR_TEST/root/scripts"
  : > "$TMPDIR_TEST/root/scripts/coherence-gate-policy.yaml"
  printf '%s\n' 'PASS coherence/negative-safety' > "$TMPDIR_TEST/manual.log"
  run python3 "$CLOSURE" --root "$TMPDIR_TEST/root" \
    --gates-log "$TMPDIR_TEST/manual.log" --out-dir "$TMPDIR_TEST/out"
  [ "$status" -eq 0 ]
  python3 - "$TMPDIR_TEST/out/coherence-closure-status.json" "$TMPDIR_TEST/out/coherence-closure-status.md" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    report = json.load(f)
assert report["evidence_from_log"] is True
assert report["evidence_verified"] is False
assert report["sections"]["gates"]["evidence"].startswith("NO VERIFICADA:")
assert report["definition_of_closed"]["gates_l4_blocking"]["verified"] is False
with open(sys.argv[2], encoding="utf-8") as f:
    markdown = f.read()
assert "Evidencia no verificada" in markdown
PY
}

@test "el informe sin log no muestra aviso de evidencia manual" {
  mkdir -p "$TMPDIR_TEST/root/scripts"
  : > "$TMPDIR_TEST/root/scripts/coherence-gate-policy.yaml"
  run python3 "$CLOSURE" --root "$TMPDIR_TEST/root" --out-dir "$TMPDIR_TEST/out"
  [ "$status" -eq 0 ]
  python3 - "$TMPDIR_TEST/out/coherence-closure-status.json" "$TMPDIR_TEST/out/coherence-closure-status.md" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    report = json.load(f)
assert report["evidence_from_log"] is False
assert "evidence" not in report["sections"]["gates"]
with open(sys.argv[2], encoding="utf-8") as f:
    markdown = f.read()
assert "Evidencia no verificada" not in markdown
PY
}
