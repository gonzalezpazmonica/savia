#!/usr/bin/env bats
# SCL-001 S3 · Enmienda 2026-12-01 (AY-1, SE-497 p2 R10): una métrica ausente
# cuenta como «no medido» y nunca promueve como medida.
# SCRIPT="scripts/learning-lifecycle.sh" y "scripts/meta-recalibra-ledger.sh"
# Ref: docs/specs/SCL-001-aprendizaje-continuo.spec.md (Slice 3, enmienda)

set -uo pipefail

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  LC="$REPO_ROOT/scripts/learning-lifecycle.sh"
  RECAL="$REPO_ROOT/scripts/meta-recalibra-ledger.sh"
  D="$BATS_TEST_TMPDIR"
}

_lp() {  # _lp <dir> <estado>: lección mínima de prueba
  mkdir -p "$1"
  printf -- '---\nid: LP-AY1\nlifecycle: %s\nprovenance: INFERRED\ncreated_utc: 2026-12-01\n---\ncuerpo\n' "$2" > "$1/LP-AY1.md"
  echo "$1/LP-AY1.md"
}

_field() {  # _field <ledger> <campo>: valor del campo en la última fila
  python3 -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1]) if l.strip()][-1]; print(r.get(sys.argv[2], "<ausente>"))' "$1" "$2"
}

@test "AY-1 negativo: canary→active sin métricas registra metric «no medido» con el motivo y sigue en canary" {
  f=$(_lp "$D" canary)
  cp "$f" "$D/antes.md"
  run bash "$LC" --file "$f" --to active --actor operadora --human-trailer "se488:ay1" \
    --reason "la operadora la quiere activa ya" --ledger "$D/l.jsonl"
  [ "$status" -eq 5 ]
  cmp -s "$f" "$D/antes.md"
  [ "$(_field "$D/l.jsonl" metric)" = "no medido" ]
  [ "$(_field "$D/l.jsonl" reason)" = "la operadora la quiere activa ya" ]
  [ "$(_field "$D/l.jsonl" status)" = "refused-no-metrics" ]
}

@test "AY-1 negativo: una sola métrica o una métrica no numérica también es «no medido»" {
  f=$(_lp "$D" canary)
  run bash "$LC" --file "$f" --to active --human-trailer "se488:ay1" --metric-before 0.4 --ledger "$D/l.jsonl"
  [ "$status" -eq 5 ]
  [ "$(_field "$D/l.jsonl" metric)" = "no medido" ]
  run bash "$LC" --file "$f" --to active --human-trailer "se488:ay1" --metric-before 0.4 --metric-after alta --ledger "$D/l.jsonl"
  [ "$status" -eq 5 ]
  [ "$(_field "$D/l.jsonl" metric)" = "no medido" ]
  grep -qx 'lifecycle: canary' "$f"
}

@test "AY-1 positivo: canary→active con las dos métricas promueve y queda «medido»" {
  f=$(_lp "$D" canary)
  run bash "$LC" --file "$f" --to active --human-trailer "se488:ay1" \
    --metric-before 0.4 --metric-after 0.9 --ledger "$D/l.jsonl"
  [ "$status" -eq 0 ]
  grep -qx 'lifecycle: active' "$f"
  [ "$(_field "$D/l.jsonl" metric)" = "medido" ]
}

@test "AY-1 recalibración: una activación sin métricas no cuenta como éxito medido" {
  cat > "$D/l.jsonl" <<'EOF'
{"id":"LP-M","from":"canary","to":"active","actor":"operadora","metric_before":"0.4","metric_after":"0.9","revert":"false"}
{"id":"LP-N","from":"canary","to":"active","actor":"operadora","metric_before":"","metric_after":"","revert":"false"}
{"id":"LP-V","from":"canary","to":"active","actor":"operadora","revert":"false"}
{"id":"LP-R","from":"canary","to":"active","actor":"operadora","status":"refused-invalid-trailer","reason":"","ts":"x"}
EOF
  run bash "$RECAL" --ledger "$D/l.jsonl" --calibration-file "$D/cal.json" --predicted 70
  [ "$status" -eq 0 ]
  [[ "$output" == *"signal_success=1"* ]]
  [[ "$output" == *"no_medido=2"* ]]
  python3 - "$D/cal.json" <<'PY'
import json, sys
runs = json.load(open(sys.argv[1]))["runs"]
assert [r["task"].split(":")[-1] for r in runs] == ["LP-M"], runs
PY
}
