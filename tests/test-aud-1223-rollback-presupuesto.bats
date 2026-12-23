#!/usr/bin/env bats
# Regresiones de las auditorías del 2026-12-23 (aprendizaje y bucles):
# registro de rollback, presupuesto de bucle y prompt del verificador.
# Ref: docs/specs/SCL-001-aprendizaje-continuo.spec.md, docs/rules/domain/loop-budget-schema.md

setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  T="$(cd "$(mktemp -d)" && pwd -P)"
  ROLLBACK="$ROOT/scripts/learning-rollback.sh"
  BUDGET="$ROOT/scripts/loop-budget-check.sh"
  VERIFY="$ROOT/scripts/loop-verify.sh"
  export LOOP_BUDGET_DIR="$T/budget"
  printf -- '---\nid: LP-r\nlifecycle: active\nprovenance: human_authored\n---\n' > "$T/lp.md"
}

teardown() {
  rm -rf "$T"
}

_budget() {  # _budget <dir>
  mkdir -p "$1"
  printf 'daily_token_cap: 1000000\ntokens_used_today: 0\nlast_reset: "%s"\n' "$(date +%F)" > "$1/loop-budget.md"
}

@test "rollback: un motivo con comillas y barras queda como JSON válido" {
  run bash "$ROLLBACK" --file "$T/lp.md" --no-git --ledger "$T/rb.jsonl" \
    --reason 'review said "safe" \ ok' --p-before '0."5' --p-after '0.4'
  [ "$status" -eq 0 ]
  python3 -I - "$T/rb.jsonl" <<'PY'
import json, sys
d = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert d["reason"] == 'review said "safe" \\ ok', d
assert d["p_consistent_before"] == '0."5' and d["p_consistent_after"] == "0.4", d
assert d["id"] == "LP-r" and d["event"] == "rollback", d
PY
}

@test "rollback: si el registro no se puede escribir no informa éxito" {
  mkdir "$T/rb.jsonl"
  run bash "$ROLLBACK" --file "$T/lp.md" --no-git --ledger "$T/rb.jsonl" --reason x
  [ "$status" -eq 6 ]
  [[ "$output" != *"ROLLBACK: LP-r"* ]]
  grep -q '^lifecycle: proposed$' "$T/lp.md"
}

@test "presupuesto: 30 sumas concurrentes no pierden ninguna" {
  _budget "$LOOP_BUDGET_DIR/sk"
  local i pids=()
  for i in $(seq 30); do
    bash "$BUDGET" --skill sk --update-tokens 1 >/dev/null 2>&1 3>&- &
    pids+=("$!")
  done
  for i in "${pids[@]}"; do wait "$i"; done
  grep -qx 'tokens_used_today: 30' "$LOOP_BUDGET_DIR/sk/loop-budget.md"
  grep -qx 'daily_token_cap: 1000000' "$LOOP_BUDGET_DIR/sk/loop-budget.md"
}

@test "presupuesto: fichero enlazado se rechaza y el destino no cambia" {
  _budget "$T/fuera"
  mkdir -p "$LOOP_BUDGET_DIR/sk"
  ln -s "$T/fuera/loop-budget.md" "$LOOP_BUDGET_DIR/sk/loop-budget.md"
  run bash "$BUDGET" --skill sk --update-tokens 2
  [ "$status" -eq 1 ]
  [[ "$output" == *symlink* ]]
  grep -qx 'tokens_used_today: 0' "$T/fuera/loop-budget.md"
}

@test "presupuesto: directorio de skill o ancestro de la base enlazados se rechazan" {
  _budget "$T/fuera/sk"
  mkdir -p "$LOOP_BUDGET_DIR"
  ln -s "$T/fuera/sk" "$LOOP_BUDGET_DIR/sk"
  run bash "$BUDGET" --skill sk --update-tokens 2
  [ "$status" -eq 1 ]
  ln -s "$T/fuera" "$T/enlace"
  LOOP_BUDGET_DIR="$T/enlace" run bash "$BUDGET" --skill sk --update-tokens 2
  [ "$status" -eq 1 ]
  grep -qx 'tokens_used_today: 0' "$T/fuera/sk/loop-budget.md"
}

@test "verificador: la ruta del worktree va escapada en la orden cd" {
  local wt='/x y; echo $(id)' line out
  out="$(bash "$VERIFY" --worktree "$wt" --skill sk --dry-run)"
  line="$(grep '1\. cd ' <<<"$out")"
  # La orden, ejecutada por una shell, solo puede tener un argumento: la ruta literal.
  eval "set -- ${line#*1. cd }"
  [ "$1" = "--" ]
  [ "$2" = "$wt" ]
  [ "$#" -eq 2 ]
}
