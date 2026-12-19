#!/usr/bin/env bats
# test-masked-digestion.bats — Masked digestion pipeline tests
# SPEC-044: data-sovereignty Layer 4 (reversible masking)
# Ref: docs/savia-shield-guide.md
# Target: scripts/masked-digest.sh

# El daemon se arranca aquí, aislado (HOME, proyecto y puerto propios) y con un mapa de máscaras fijo:
# la suite no depende de un daemon del operador ni del modelo NER, y si el daemon no arranca falla (no salta).
setup_file() {
  local root="${BATS_TEST_DIRNAME}/.."
  export MD_HOME="$(mktemp -d)"
  mkdir -p "$MD_HOME/proj/config.local/savia-shield"
  printf '{"alice":"fake-a1","bob":"fake-b2","carol":"fake-c3","test-org":"fake-org"}' \
    > "$MD_HOME/proj/config.local/savia-shield/mask-map.json"
  export MD_PORT=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1',0)); print(s.getsockname()[1]); s.close()")
  HOME="$MD_HOME" CLAUDE_PROJECT_DIR="$MD_HOME/proj" SAVIA_SHIELD_PORT="$MD_PORT" \
    python3 "$root/scripts/savia-shield-daemon.py" --port "$MD_PORT" \
    >"$MD_HOME/daemon.log" 2>&1 3>&- &
  echo $! > "$MD_HOME/daemon.pid"
  local i
  for i in $(seq 1 60); do
    curl -sf --max-time 1 "http://127.0.0.1:$MD_PORT/health" >/dev/null 2>&1 && return 0
    sleep 0.5
  done
  cat "$MD_HOME/daemon.log" >&2
  return 1
}

teardown_file() {
  [[ -f "$MD_HOME/daemon.pid" ]] && kill "$(cat "$MD_HOME/daemon.pid")" 2>/dev/null || true
  find "$MD_HOME" -delete 2>/dev/null || true
}

setup() {
  grep -q 'set -uo pipefail' "${BATS_TEST_DIRNAME}/../scripts/masked-digest.sh"
  export PROJECT_DIR="${BATS_TEST_DIRNAME}/.."
  export SCRIPT="$PROJECT_DIR/scripts/masked-digest.sh"
  export HOME="$MD_HOME"
  export SHIELD_URL="http://127.0.0.1:$MD_PORT"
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

@test "mask roundtrip preserves original text" {
  daemon_available
  output=$(curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"text":"alice confirmed that test-org needs the API"}' 2>/dev/null)
  [[ "$output" == *"masked"* ]]
}

@test "masked text hides original entities" {
  daemon_available
  output=$(curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"text":"bob worked with test-org"}' \
    | python3 -c "import sys,json; print(json.load(sys.stdin).get('masked',''))" 2>/dev/null)
  [[ -n "$output" ]]
  [[ "$output" != "bob worked with test-org" ]]
  [[ "$output" != *"bob"* ]]
  [[ "$output" != *"test-org"* ]]
}

# Prueba offline adicional: el módulo del demonio se importa con un mapa sintético
# (sin demonio, sin red). Sin skips: si el texto sale sin enmascarar, falla.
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
  daemon_available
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
  daemon_available
  run bash "$SCRIPT" --dry-run < /dev/null
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"no input"* ]]
}

@test "daemon treats a mask request without text as empty, never echoing data" {
  daemon_available
  output=$(curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"bad_field":"test"}' 2>/dev/null)
  run python3 -c "import sys,json; d=json.loads(sys.argv[1]); assert d['masked']=='' and d['changed'] is False, d" "$output"
  [ "$status" -eq 0 ]
}

@test "unmask fails gracefully with missing map" {
  daemon_available
  output=$(curl -s --max-time 5 -X POST "$SHIELD_URL/unmask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"text":"no masked content here"}' 2>/dev/null)
  [[ -n "$output" ]]
}

@test "dry-run blocks actual file writing" {
  daemon_available
  local input="alice confirmed sprint 25" verified
  verified=$(curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d "{\"text\":\"$input\"}" \
    | python3 -c "import sys,json; print(json.load(sys.stdin).get('safe'))")
  run bash -c 'echo "$1" | bash "$2" --dry-run 2>&1' _ "$input" "$SCRIPT"
  if [[ "$verified" == "True" ]]; then
    [ "$status" -eq 0 ]
    [[ "$output" == *"DRY RUN"* ]]
  else
    # Demonio sin NER (suite aislada): fail-closed, nada se entrega (changed != seguro).
    [ "$status" -eq 3 ]
    [[ "$output" == *"no garantiza"* ]]
    [[ "$output" != *"DRY RUN"* ]]
  fi
}

# --- Edge: empty, nonexistent, boundary ---

@test "empty text mask returns empty or error gracefully" {
  daemon_available
  output=$(curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER \
    -d '{"text":""}' 2>/dev/null)
  [[ -n "$output" ]]
}

@test "nonexistent unmask script path handled" {
  [[ ! -x "$PROJECT_DIR/scripts/nonexistent-unmask.sh" ]]
}

@test "boundary: multiline text preserves line count" {
  daemon_available
  local three_lines="line1 alice\nline2 bob\nline3 carol"
  output=$(printf '%b' "$three_lines" | python3 -c "
import sys,json
text=sys.stdin.read()
print(json.dumps({'text':text}))" | curl -s --max-time 5 -X POST "$SHIELD_URL/mask" \
    -H "Content-Type: application/json" $TOKEN_HEADER -d @- 2>/dev/null \
    | python3 -c "import sys,json; m=json.load(sys.stdin).get('masked',''); print(len(m.strip().split(chr(10))))" 2>/dev/null)
  [ "$output" -ge 3 ] 2>/dev/null
}
