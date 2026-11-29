#!/usr/bin/env bats
# Ref: docs/evidence/barridos/20261127-barrido-aritmetica.md
# Barrido de evaluación aritmética (2026-11-27). Dos scripts meten en (( )) o
# $(( )) un valor leído de un fichero de datos sin comprobar que es un entero.
# Bash evalúa los índices de array de forma recursiva: 'HOME[$(orden)]'
# ejecuta la orden. Cada test planta el payload, comprueba que el centinela NO
# aparece y que el caso legítimo sigue igual.
#   - confidence-calibrate.sh: data/confidence-log.jsonl lo escribe el modelo
#     (confidence-protocol, paso 8.5), así que .confidence es salida de modelo.
#   - contract-pin.sh: .version del catálogo de digests (fichero editable).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SENTINEL="$BATS_TEST_TMPDIR/pwned"
  PAYLOAD="HOME[\$(touch $SENTINEL)]"
  PROJ="$BATS_TEST_TMPDIR/proj"
  mkdir -p "$PROJ/data"
}

# ── confidence-calibrate.sh ─────────────────────────────────────────────────

@test "confidence-calibrate report: confidence con payload no ejecuta órdenes" {
  jq -cn --arg c "$PAYLOAD" '{confidence:$c, success:true}' > "$PROJ/data/confidence-log.jsonl"
  echo '{"confidence":90,"success":true}' >> "$PROJ/data/confidence-log.jsonl"
  run env PROJECT_ROOT="$PROJ" bash "$REPO_ROOT/scripts/confidence-calibrate.sh" report
  [ ! -e "$SENTINEL" ]
  [ "$status" -eq 0 ]
  [[ "$output" == *"ignorada"* ]]
}

@test "confidence-calibrate report: entradas numéricas se clasifican por banda" {
  printf '%s\n' '{"confidence":90,"success":true}' '{"confidence":50,"success":false}' \
    > "$PROJ/data/confidence-log.jsonl"
  run env PROJECT_ROOT="$PROJ" bash "$REPO_ROOT/scripts/confidence-calibrate.sh" report
  [ "$status" -eq 0 ]
  [[ "$output" == *"Per-Band Accuracy"* ]]
  [[ "$output" != *"ignorada"* ]]
}

# ── contract-pin.sh ─────────────────────────────────────────────────────────

@test "contract-pin pin: versión del catálogo con payload no ejecuta órdenes" {
  local cat="$BATS_TEST_TMPDIR/contract-digests.json"
  printf '{"x":1}\n' > "$BATS_TEST_TMPDIR/c.json"
  jq -n --arg v "$PAYLOAD" '{demo:{current:{digest:"sha256:viejo",version:$v,path:"c.json"}}}' > "$cat"
  run env CONTRACT_DIGESTS_FILE="$cat" bash "$REPO_ROOT/scripts/contract-pin.sh" \
    pin demo --path "$BATS_TEST_TMPDIR/c.json"
  [ ! -e "$SENTINEL" ]
  [ "$status" -ne 0 ]
}

@test "contract-pin pin: versión numérica legítima sube en uno" {
  local cat="$BATS_TEST_TMPDIR/contract-digests.json"
  printf '{"x":2}\n' > "$BATS_TEST_TMPDIR/c.json"
  jq -n '{demo:{current:{digest:"sha256:viejo",version:3,path:"c.json"}}}' > "$cat"
  run env CONTRACT_DIGESTS_FILE="$cat" bash "$REPO_ROOT/scripts/contract-pin.sh" \
    pin demo --path "$BATS_TEST_TMPDIR/c.json"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.demo.current.version' "$cat")" = "4" ]
}
