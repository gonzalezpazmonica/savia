#!/usr/bin/env bats
# Auditoría externa Codex 2026-12-11 (cadena de auditoría): reproducciones de
# P1.1 (hash de exchange), P1.3 (firma obligatoria con clave), P1.4 (append
# concurrente), P2.1 (chain_id con ruta), P2.2 (ledger vacío) y P2.3 (archivadas).

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$CLAUDE_PROJECT_DIR"
  export SAVIA_AUDIT_KEY="$BATS_TEST_TMPDIR/nokey"
}

teardown() { cd /; }

@test "P1.1 exchange: contenido cambiado con hash arbitrario NO es INTACT" {
  d="$BATS_TEST_TMPDIR/ex"; mkdir -p "$d/coordinacion/exchange"
  echo '{"ts":"x","instance":"b","type":"t","content":"manipulado","prev_hash":"genesis","hash":"arbitrary"}' > "$d/coordinacion/exchange/b.jsonl"
  run bash scripts/exchange-ledger.sh verify --instance b --project "$d"
  [ "$status" -eq 1 ]
  [[ "$output" == *"hash"* ]]
}

@test "P1.1 exchange: cadena legítima sigue siendo INTACT" {
  d="$BATS_TEST_TMPDIR/ex2"
  bash scripts/exchange-ledger.sh append --instance ok --type t --content a --project "$d" >/dev/null
  bash scripts/exchange-ledger.sh append --instance ok --type t --content b --project "$d" >/dev/null
  run bash scripts/exchange-ledger.sh verify --instance ok --project "$d"
  [ "$status" -eq 0 ]
  [[ "$output" == *"INTACT (2 entries)"* ]]
}

@test "P1.3 audit: con clave, fila sin firma con entry_hash recalculado FALLA" {
  bash scripts/audit-chain-append.sh forj a x verdict=pass >/dev/null
  F="$CLAUDE_PROJECT_DIR/output/audit/forj.jsonl"
  python3 - "$F" <<'PY'
import json, sys, hashlib
p = sys.argv[1]
d = json.loads(open(p).readline())
d.pop("entry_hash"); d.pop("signature", None)
d["verdict"] = "fail"
body = json.dumps(d, separators=(",", ":"))
d["entry_hash"] = "sha256:" + hashlib.sha256(body.encode()).hexdigest()
open(p, "w").write(json.dumps(d, separators=(",", ":")) + "\n")
PY
  printf 'clave-local-de-prueba' > "$BATS_TEST_TMPDIR/key"
  export SAVIA_AUDIT_KEY="$BATS_TEST_TMPDIR/key"
  run bash scripts/audit-chain-verify.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"sin firma"* ]]
}

@test "P1.4 audit: 12 append concurrentes dejan la cadena íntegra" {
  for i in $(seq 1 12); do
    bash scripts/audit-chain-append.sh conc a x n=$i >/dev/null &
  done
  wait
  run bash scripts/audit-chain-verify.sh
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$CLAUDE_PROJECT_DIR/output/audit/conc.jsonl")" -eq 12 ]
}

@test "P1.4 exchange: 12 append concurrentes dejan la cadena íntegra" {
  d="$BATS_TEST_TMPDIR/exc"
  for i in $(seq 1 12); do
    bash scripts/exchange-ledger.sh append --instance c --type t --content "n$i" --project "$d" >/dev/null &
  done
  wait
  run bash scripts/exchange-ledger.sh verify --instance c --project "$d"
  [ "$status" -eq 0 ]
  [[ "$output" == *"INTACT (12 entries)"* ]]
}

@test "P2.1 audit: chain_id con separadores de ruta se rechaza y no escapa" {
  run bash scripts/audit-chain-append.sh "../../../escaped" a x
  [ "$status" -eq 2 ]
  [ ! -e "$BATS_TEST_TMPDIR/escaped.jsonl" ]
  [ ! -e "$CLAUDE_PROJECT_DIR/../escaped.jsonl" ]
}

@test "P2.1 exchange: instance con separadores de ruta se rechaza" {
  d="$BATS_TEST_TMPDIR/exp"
  run bash scripts/exchange-ledger.sh append --instance "../../x" --type t --content a --project "$d"
  [ "$status" -ne 0 ]
  [ ! -e "$d/x.jsonl" ]
}

@test "P2.2 exchange: ledger existente pero vacío NO es INTACT" {
  d="$BATS_TEST_TMPDIR/exv"; mkdir -p "$d/coordinacion/exchange"
  : > "$d/coordinacion/exchange/e.jsonl"
  run bash scripts/exchange-ledger.sh verify --instance e --project "$d"
  [ "$status" -eq 1 ]
}

@test "P2.3 audit verify: cadena archivada manipulada se detecta" {
  bash scripts/audit-chain-append.sh arc a x >/dev/null
  bash scripts/audit-chain-append.sh arc a x >/dev/null
  F="$CLAUDE_PROJECT_DIR/output/audit/arc.jsonl"
  touch -d '200 days ago' "$F"
  bash scripts/audit-chain-prune.sh >/dev/null
  [ ! -f "$F" ]
  run bash scripts/audit-chain-verify.sh
  [ "$status" -eq 0 ]
  # manipular la archivada
  gunzip -c "$CLAUDE_PROJECT_DIR/output/audit/archive/arc.jsonl.gz" | sed 's/"action":"x"/"action":"y"/' | gzip > "$BATS_TEST_TMPDIR/m.gz"
  cp "$BATS_TEST_TMPDIR/m.gz" "$CLAUDE_PROJECT_DIR/output/audit/archive/arc.jsonl.gz"
  run bash scripts/audit-chain-verify.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"arc"* ]]
}
