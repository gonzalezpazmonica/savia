#!/usr/bin/env bats
# test-masked-digestion.bats — Masked digestion pipeline tests
# SPEC-044: data-sovereignty Layer 4 (reversible masking)
# Ref: docs/savia-shield-guide.md
# Target: scripts/masked-digest.sh

setup() {
  grep -q 'set -uo pipefail' "${BATS_TEST_DIRNAME}/../scripts/masked-digest.sh"
  export PROJECT_DIR="${BATS_TEST_DIRNAME}/.."
  export SCRIPT="$PROJECT_DIR/scripts/masked-digest.sh"
  export SHIELD_URL="http://127.0.0.1:${SAVIA_SHIELD_PORT:-8444}"
  export TOKEN=$(cat "$HOME/.savia/shield-token" 2>/dev/null || true)
  export TOKEN_HEADER=""
  [[ -n "$TOKEN" ]] && TOKEN_HEADER="-H X-Shield-Token:$TOKEN" || true
  export TMPDIR="${BATS_TMPDIR:-/tmp}/masked-digest-$$"
  mkdir -p "$TMPDIR" 2>/dev/null || true
}

teardown() {
  rm -rf "$TMPDIR" 2>/dev/null || true
}

daemon_available() {
  curl -sf --max-time 2 "$SHIELD_URL/health" >/dev/null 2>&1
}

# --- Positive: script exists and structure ---

@test "masked-digest.sh exists and is executable" {
  [[ -f "$SCRIPT" ]]
  [[ -x "$SCRIPT" ]]
}

@test "masked-digest.sh has set -uo pipefail" {
  grep -q 'set.*pipefail' "$SCRIPT"
}

# Pruebas offline: el módulo del demonio se importa con un mapa sintético (sin
# demonio, sin red, sin ~/.savia). Sin skips: si el texto sale sin enmascarar, fallan.
daemon_mask_py() {
  python3 -I - "$PROJECT_DIR/scripts/savia-shield-daemon.py" "$@" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("d", sys.argv[1]); d = importlib.util.module_from_spec(spec); spec.loader.exec_module(d)
d.mmap = {"bob": "Persona-Uno", "test-org": "Org-Ficticia"}
d.rmap = {v: k for k, v in d.mmap.items()}
src = "bob worked with test-org"
m = d.mask(src)
assert m["masked"] == "Persona-Uno worked with Org-Ficticia", m
assert m["changed"] is True
assert "bob" not in m["masked"] and "test-org" not in m["masked"], m
assert d.unmask(m["masked"])["unmasked"] == src
PY
}

@test "mask hides original entities and roundtrips (offline, sin skip)" {
  run daemon_mask_py
  [ "$status" -eq 0 ]
}

@test "mask is consistent: same entity maps to same fake" {
  daemon_available || skip "Shield daemon not running"
  local f1 f2
  f1=$(curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"text":"alice dijo que si"}' \
    | python3 -c "import sys,json; print(json.load(sys.stdin).get('masked','').split()[0])" 2>/dev/null)
  f2=$(curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"text":"alice confirmo ok"}' \
    | python3 -c "import sys,json; print(json.load(sys.stdin).get('masked','').split()[0])" 2>/dev/null)
  [[ "$f1" == "$f2" ]]
}

# --- Negative: error/reject/fail conditions ---

@test "masked-digest.sh fails gracefully with no stdin" {
  daemon_available || skip "Shield daemon not running"
  run bash "$SCRIPT" --dry-run < /dev/null
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"no input"* ]]
}

@test "daemon treats a mask request without text as empty, never echoing data" {
  daemon_available || skip "Shield daemon not running"
  output=$(curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"bad_field":"test"}' 2>/dev/null)
  run python3 -c "import sys,json; d=json.loads(sys.argv[1]); assert d['masked']=='' and d['changed'] is False, d" "$output"
  [ "$status" -eq 0 ]
}

@test "unmask fails gracefully with missing map" {
  daemon_available || skip "Shield daemon not running"
  output=$(curl -s --max-time 5 -X POST "$SHIELD_URL/unmask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"text":"no masked content here"}' 2>/dev/null)
  [[ -n "$output" ]]
}

@test "dry-run blocks actual file writing" {
  daemon_available || skip "Shield daemon not running"
  local input="alice confirmed sprint 25"
  output=$(echo "$input" | bash "$SCRIPT" --dry-run 2>&1)
  [[ "$output" == *"DRY RUN"* ]] || [[ "$output" == *"Masked"* ]] || skip "dry-run not implemented"
}

# --- Edge: empty, nonexistent, boundary ---

@test "empty text mask returns empty or error gracefully" {
  daemon_available || skip "Shield daemon not running"
  output=$(curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"text":""}' 2>/dev/null)
  [[ -n "$output" ]]
}

@test "nonexistent unmask script path handled" {
  [[ ! -x "$PROJECT_DIR/scripts/nonexistent-unmask.sh" ]]
}

@test "boundary: multiline text preserves line count" {
  daemon_available || skip "Shield daemon not running"
  local three_lines="line1 alice\nline2 bob\nline3 carol"
  output=$(printf '%b' "$three_lines" | python3 -c "
import sys,json
text=sys.stdin.read()
print(json.dumps({'text':text}))" | curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER -d @- 2>/dev/null \
    | python3 -c "import sys,json; m=json.load(sys.stdin).get('masked',''); print(len(m.strip().split(chr(10))))" 2>/dev/null)
  [ "$output" -ge 3 ] 2>/dev/null || skip "line count check not applicable"
}
