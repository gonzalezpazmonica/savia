#!/usr/bin/env bats
# tests/test-aud14-enterprise-migrate-ledger.bats — auditoría Codex aud14
# P1: ledger concurrente sin serialización; P2: manifest no atómico; P2: destinos symlink.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export LEDGER_DIR="$T/ledger" LEDGER="$T/ledger/adoption-ledger.jsonl"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$T/ok.sh"
  export VALIDATE_SCRIPT="$T/ok.sh" GATE_SCRIPT="$T/ok.sh"
  python3 -c 'import json,sys; json.dump({"body_id":"c","version":"1","entries":[{"id":"CRIT-1","ambito":"a","dureza":"blanda","principio":"p"}]}, open(sys.argv[1],"w"))' "$T/card.json"
}

teardown() {
  cd /
  [[ -n "${T:-}" && -d "$T" ]] && rm -rf "$T"
  return 0
}

@test "P1: adopciones concurrentes mantienen la cadena de hashes íntegra" {
  for i in 1 2 3 4 5 6 7 8; do
    ( printf 'y\nsig%s\n' "$i" | bash "$REPO/scripts/corporate-adopt.sh" "$T/card.json" >/dev/null 2>&1 ) &
  done
  wait
  run python3 - "$LEDGER" <<'PY'
import hashlib, json, sys
prev = "genesis"; n = 0
for line in open(sys.argv[1], "rb"):
    d = json.loads(line)
    if d["prev_ledger_hash"] != prev:
        print("CADENA ROTA en registro", n); sys.exit(1)
    prev = hashlib.sha256(line).hexdigest(); n += 1
print(n)
PY
  [ "$status" -eq 0 ]
  [ "$output" = "8" ]
  source "$REPO/scripts/lib/corporate-ledger.sh"
  run cl_verify_checkpoint "$LEDGER"
  [ "$status" -eq 0 ]
}

@test "P2: un LEDGER que es symlink se rechaza y no se escribe el destino" {
  mkdir -p "$LEDGER_DIR"; : > "$T/victima"
  ln -s "$T/victima" "$LEDGER"
  run bash -c "printf 'y\nsig\n' | bash '$REPO/scripts/corporate-adopt.sh' '$T/card.json'"
  [ "$status" -ne 0 ]
  [ ! -s "$T/victima" ]
}

@test "P2: manifest symlink se rechaza en enable" {
  P="$T/proj"; mkdir -p "$P/.claude/enterprise"
  echo '{"modules":{"m":{"enabled":false}}}' > "$T/real.json"
  ln -s "$T/real.json" "$P/.claude/enterprise/manifest.json"
  CLAUDE_PROJECT_DIR="$P" run bash "$REPO/scripts/enterprise/enterprise-migrate.sh" enable m
  [ "$status" -ne 0 ]
  grep -q '"enabled":false' "$T/real.json"
}

@test "P2: fallo de serialización no trunca el manifest" {
  M="$T/manifest.json"; echo '{"modules":{"m":{"enabled":false}}}' > "$M"
  run python3 - "$REPO" "$M" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("h", sys.argv[1] + "/scripts/lib/enterprise-migrate-helpers.py")
h = importlib.util.module_from_spec(spec); spec.loader.exec_module(h)
def boom(obj, f, **k):
    f.write('{"parcial":'); raise OSError("disco lleno")
h.json.dump = boom
try:
    h.cmd_enable(sys.argv[2], "m")
except OSError:
    pass
PY
  run python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["modules"]["m"]["enabled"])' "$M"
  [ "$status" -eq 0 ]
  [ "$output" = "False" ]
  [ -z "$(ls "$T" | grep -v -E '^(manifest.json|card.json|ok.sh|real.json)$')" ]
}
