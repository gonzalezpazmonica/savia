#!/usr/bin/env bats
# tests/test-se-263-s567.bats — Tests for SE-263 S5+S6+S7
# Ref: docs/specs/SE-263-federacion.spec.md

setup() {
  set -uo pipefail
  cd "$BATS_TEST_DIRNAME/.."
  SCRIPT="scripts/exchange-ledger.sh"
}

teardown() {
  cd /
}

# ── S5: A2A Server ──

@test "S5-T01: A2A server script exists and is executable" {
  [[ -f "scripts/a2a-server.py" ]]
  [[ -x "scripts/a2a-server.py" ]]
}

@test "S5-T02: A2A skills allowlist exists" {
  [[ -f "config/a2a-skills-allowlist.yaml" ]]
}

@test "S5-T03: all 5 v1 skills are allowlisted" {
  python3 -c "
import yaml
d = yaml.safe_load(open('config/a2a-skills-allowlist.yaml'))
for s in ['situacion.query','commitment.propose','commitment.ack','dependency.notify','handoff.request']:
    assert d['skills'][s]['allow'] == True, f'{s} not allowed'
"
}

@test "S5-T04: default is deny (new skills blocked)" {
  python3 -c "
import yaml
d = yaml.safe_load(open('config/a2a-skills-allowlist.yaml'))
assert d['default'] == 'deny'
"
}

@test "S5-T05: bind-gate aborts on non-declared interface" {
  run timeout 3 python3 scripts/a2a-server.py --host 0.0.0.0 --allowed-interface 127.0.0.1 --port 19876
  [ "$status" -eq 1 ]
  [[ "$output" =~ "BIND-GATE ABORT" ]]
}

@test "S5-T06: A2A server starts on declared interface" {
  run timeout 20 python3 tests/fixtures/a2a_probe.py scripts/a2a-server.py normal
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "S5-T07: allowlist has only 5 skills (closed set)" {
  python3 -c "
import yaml
d = yaml.safe_load(open('config/a2a-skills-allowlist.yaml'))
assert len(d['skills']) == 5
"
}

# ── S6: Exchange Ledger ──

@test "S6-T01: exchange-ledger.sh exists and is executable" {
  [[ -f "scripts/exchange-ledger.sh" ]]
  [[ -x "scripts/exchange-ledger.sh" ]]
}

@test "S6-T02: append creates ledger with hash chain" {
  local dir
  dir=$(mktemp -d)
  run bash scripts/exchange-ledger.sh append --instance test --type commitment --content "test" --project "$dir" 2>&1
  [ "$status" -eq 0 ]
  [[ -f "$dir/coordinacion/exchange/test.jsonl" ]]
  grep -q '"prev_hash": "genesis"' "$dir/coordinacion/exchange/test.jsonl"
  rm -rf "$dir"
}

@test "S6-T03: verify detects broken chain" {
  local dir
  dir=$(mktemp -d)
  mkdir -p "$dir/coordinacion/exchange"
  # Create a ledger with broken chain
  echo '{"ts":"x","instance":"b","type":"t","content":"","prev_hash":"genesis","hash":"bad"}' > "$dir/coordinacion/exchange/b.jsonl"
  echo '{"ts":"y","instance":"b","type":"t","content":"","prev_hash":"wrong","hash":"bad2"}' >> "$dir/coordinacion/exchange/b.jsonl"
  run bash scripts/exchange-ledger.sh verify --instance b --project "$dir" 2>&1
  rm -rf "$dir"
  [ "$status" -eq 1 ]
  [[ "$output" =~ "BROKEN chain at line 2" ]]
}

@test "S6-T04: show displays ledger (using default path)" {
  mkdir -p coordinacion/exchange
  echo '{"ts":"x","instance":"s-test","type":"t","content":"","prev_hash":"genesis","hash":"h"}' > coordinacion/exchange/s-test.jsonl
  run bash scripts/exchange-ledger.sh show --instance s-test
  rm -f coordinacion/exchange/s-test.jsonl
  [[ "$output" =~ "genesis" ]]
}

@test "S6-T05: cmd_append without --type fails with error" {
  run bash "$SCRIPT" append --instance test --project "$BATS_TEST_TMPDIR"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--type required"* ]]
  [[ ! -s "$BATS_TEST_TMPDIR/coordinacion/exchange/test.jsonl" ]]
}

@test "S6-T06: missing --instance is rejected and usage shown without command" {
  run bash "$SCRIPT" verify
  [ "$status" -eq 1 ]
  [[ "$output" == *"--instance required"* ]]
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "S6-T07: cmd_show of a nonexistent ledger says so; cmd_verify of an intact chain passes" {
  run bash "$SCRIPT" show --instance nadie --project "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No ledger for nadie"* ]]
  bash "$SCRIPT" append --instance ok --type t --content a --project "$BATS_TEST_TMPDIR"
  bash "$SCRIPT" append --instance ok --type t --content b --project "$BATS_TEST_TMPDIR"
  run bash "$SCRIPT" verify --instance ok --project "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"INTACT (2 entries)"* ]]
}

@test "S7-T04: exchange ledger verify works on empty ledger" {
  run bash scripts/exchange-ledger.sh verify --instance nonexistent
  [[ "$status" -eq 0 ]]
  [[ "$output" =~ "no ledger" ]]
}

@test "S7-T05: all 5 v1 skills are read-only or documented" {
  python3 -c "
import yaml
d = yaml.safe_load(open('config/a2a-skills-allowlist.yaml'))
readonly = [s for s,v in d['skills'].items() if v.get('readOnly')]
assert len(readonly) >= 2  # situacion.query + dependency.notify are read-only
"
}
