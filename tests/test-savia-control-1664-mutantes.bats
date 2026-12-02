#!/usr/bin/env bats
# Auditoría de mutación de #1664 (1368d9188): classify() de scripts/savia-control.py.
# REJECTED dice que el efecto no ocurrió y deja el ámbito resoluble: solo el estado
# exacto ABANDONED (o el FAILED con sonda definitiva) puede llevar ahí. Cualquier otra
# grafía del estado, y cualquier PREPARED, queda INDETERMINATE (fail-closed, R5).
# Ref: docs/specs/SE-498-global-stop-cross-executor-revocation.spec.md (R5),
#      docs/evidence/mutacion/pr1664-control.md (supervivientes M17-M19; los dos
#      últimos tests dan un segundo asesino a M01-M03, M05, M11 y M15 y a la mezcla de clases).
# Cada test trabaja en su BATS_TEST_TMPDIR (ver fixtures/savia-control/setup.bash).

load fixtures/savia-control/setup

setup() { setup_control; }

teardown() { unset SAVIA_EFFECT_LEDGER SAVIA_CONTROL_DIR MERGE_SPRINT_HOME GH_STUB_DIR; }

ledger() { printf '%s\n' "$@" > "$SAVIA_EFFECT_LEDGER"; }

@test "M17 invalid: 'abandoned' en minúsculas no es ABANDONED y queda INDETERMINATE" {
  ledger '{"effect_id":"lo1","state":"abandoned","executor":"a"}'
  sc pause --scope executor:a --reason x
  run sc reconcile; echo "$output"
  [ "$status" -eq 5 ]
  [[ "$output" == *"INDETERMINATE lo1"* ]]
  [[ "$output" != *"REJECTED lo1"* ]]
}

@test "M18: un estado que solo contiene ABANDONED (NOT_ABANDONED) queda INDETERMINATE" {
  ledger '{"effect_id":"sub1","state":"NOT_ABANDONED","executor":"a"}'
  sc pause --scope executor:a --reason x
  run sc reconcile; echo "$output"
  [ "$status" -eq 5 ]
  [[ "$output" == *"INDETERMINATE sub1"* ]]
  [[ "$output" != *"REJECTED sub1"* ]]
}

@test "M18 invalid: una lista con ABANDONED como estado no es el estado ABANDONED" {
  ledger '{"effect_id":"lst1","state":["ABANDONED"],"executor":"a"}'
  sc pause --scope executor:a --reason x
  run sc reconcile; echo "$output"
  [ "$status" -eq 5 ]
  [[ "$output" == *"INDETERMINATE lst1"* ]]
  [[ "$output" != *"REJECTED lst1"* ]]
}

@test "M19 boundary: ' ABANDONED ' con espacios no se normaliza y queda INDETERMINATE" {
  ledger '{"effect_id":"sp1","state":" ABANDONED ","executor":"a"}'
  sc pause --scope executor:a --reason x
  run sc reconcile; echo "$output"
  [ "$status" -eq 5 ]
  [[ "$output" == *"INDETERMINATE sp1"* ]]
  [[ "$output" != *"REJECTED sp1"* ]]
}

@test "R5 mixto: un ABANDONED resuelto no tapa un PREPARED incierto del mismo ámbito" {
  ledger '{"effect_id":"ab1","state":"ABANDONED","executor":"a"}' '{"effect_id":"p1","state":"PREPARED","executor":"a"}'
  sc pause --scope executor:a --reason x
  run sc reconcile; echo "$output"
  [ "$status" -eq 5 ]
  [[ "$output" == *"REJECTED ab1"* ]]
  [[ "$output" == *"INDETERMINATE p1"* ]]
  tail -1 "$SAVIA_CONTROL_DIR/control.jsonl" | python3 -I -c '
import json, sys
rec = json.load(sys.stdin)
assert rec["op"] == "reconcile", rec
scope = [s for s in rec["scopes"] if s["scope"] == "executor:a"]
assert len(scope) == 1, rec
assert scope[0]["indeterminate"] == ["p1"], rec
assert scope[0]["resolved"] == ["ab1"], rec'
}

@test "R5 negativo (fail): con el guion retirado presente y fallando, PREPARED sigue INDETERMINATE y no se invoca" {
  local viejo="$R/scripts/effect-""ledger.py"
  printf '#!/usr/bin/env python3\nimport pathlib,sys\npathlib.Path(sys.argv[0]+".llamado").write_text("x")\nsys.exit(1)\n' > "$viejo"
  ledger '{"effect_id":"p2","state":"PREPARED","executor":"a","irreversible":true}'
  sc pause --scope executor:a --reason x
  run sc reconcile; echo "$output"
  [ "$status" -eq 5 ]
  [[ "$output" == *"INDETERMINATE p2 [executor:a] (irreversible"* ]]
  [ ! -e "$viejo.llamado" ]
}

@test "M18 empty: un estado de cadena vacía no es ABANDONED y queda INDETERMINATE" {
  ledger '{"effect_id":"vac1","state":"","executor":"a"}'
  sc pause --scope executor:a --reason x
  run sc reconcile; echo "$output"
  [ "$status" -eq 5 ]
  [[ "$output" == *"INDETERMINATE vac1"* ]]
  [[ "$output" != *"REJECTED vac1"* ]]
}

@test "M18 boundary: ABANDONED con sufijo (ABANDONED_OK) no es ABANDONED y queda INDETERMINATE" {
  ledger '{"effect_id":"suf1","state":"ABANDONED_OK","executor":"a"}'
  sc pause --scope executor:a --reason x
  run sc reconcile; echo "$output"
  [ "$status" -eq 5 ]
  [[ "$output" == *"INDETERMINATE suf1"* ]]
  [[ "$output" != *"REJECTED suf1"* ]]
}

@test "R5 zero: un estado numérico 0 no casa con ninguna fila y queda INDETERMINATE" {
  ledger '{"effect_id":"cero1","state":0,"executor":"a"}'
  sc pause --scope executor:a --reason x
  run sc reconcile; echo "$output"
  [ "$status" -eq 5 ]
  [[ "$output" == *"INDETERMINATE cero1"* ]]
  [[ "$output" != *"REJECTED cero1"* ]]
}
