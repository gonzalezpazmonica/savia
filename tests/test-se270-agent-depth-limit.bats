#!/usr/bin/env bats
# SE-270 S4 — scripts/agent-depth-limit.sh: el límite de profundidad falla cerrado.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export REPO_ROOT="$T" AGENTS_DIR="$T/agents"
  unset MAX_DEPTH
  mkdir -p "$AGENTS_DIR"
  # Cadena a → b → c → d: profundidad 3.
  local pair
  for pair in a:b b:c c:d; do
    printf -- '---\npermission.task:\n  allowlist: [%s]\n---\n' "${pair#*:}" > "$AGENTS_DIR/${pair%:*}.md"
  done
  printf -- '---\n---\n' > "$AGENTS_DIR/d.md"
}

teardown() { rm -rf "$T"; }

depth() { run bash "$ROOT/scripts/agent-depth-limit.sh" --output "$T/graph.md" "$@"; }

@test "SE-270: cadena dentro del limite pasa" {
  depth --max-depth 3
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS"* ]]
}

@test "SE-270: cadena que excede el limite falla" {
  depth
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL"* ]]
}

@test "SE-270: --max-depth no decimal es error de uso, nunca PASS" {
  local v
  for v in 2x abc '' -1 010 '2 ' 1+9 9999999999999999999 'HOME[$(touch '"$T"'/pwn)]'; do
    depth --max-depth "$v"
    [ "$status" -eq 2 ]
    [[ "$output" != *"PASS"* ]]
    [ ! -e "$T/graph.md" ]
  done
  [ ! -e "$T/pwn" ]
}

@test "SE-270: MAX_DEPTH del entorno no decimal es error de uso" {
  MAX_DEPTH=2x depth
  [ "$status" -eq 2 ]
  [[ "$output" != *"PASS"* ]]
}
