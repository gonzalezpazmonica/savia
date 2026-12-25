#!/usr/bin/env bats
# validate-layer-contract.sh corre en cada Edit|Write: savia-env.sh se carga una sola vez por llamada,
# dentro del plazo propio. Cargarlo antes de savia_deadline lo ejecutaba dos veces (el plazo relanza el
# hook) y puso en rojo el Hook Latency Gate tras #1849.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOK="${LAYER_HOOK:-$ROOT/.claude/hooks/validate-layer-contract.sh}"
  WS="$(mktemp -d "${BATS_TEST_TMPDIR}/ws.XXXXXX")"
  mkdir -p "$WS/bin" "$WS/projects/uno" "$WS/projects/dos"
  CALLS="$WS/git.calls"
  printf '#!/bin/sh\necho "$@" >> "%s"\nexec %s "$@"\n' "$CALLS" "$(command -v git)" > "$WS/bin/git"
  chmod +x "$WS/bin/git"
}

run_hook() {
  printf '%s\n' "$1" | env -u SAVIA_PROJECT_SLUG -u SAVIA_WORKSPACE_DIR CLAUDE_PROJECT_DIR="$WS" \
    PATH="$WS/bin:$PATH" bash "$HOOK"
}

@test "savia-env runs once per call, not once per process of the deadline" {
  run run_hook '{"tool_name":"Edit","tool_input":{"file_path":"src/a.txt","new_string":"x"}}'
  [[ "$status" -eq 0 ]]
  [[ "$(grep -c -- '--abbrev-ref HEAD' "$CALLS")" -eq 1 ]]
}

@test "negative: a Core file that references Enterprise is still blocked" {
  run run_hook '{"tool_name":"Edit","tool_input":{"file_path":"CLAUDE.md","new_string":"@.claude/enter''prise/x.md"}}'
  [[ "$status" -eq 2 ]]
  [[ "$output" == *"layer contract violation"* ]]
}

@test "negative: an input without a path is still blocked" {
  run run_hook '{"tool_name":"Bash","tool_input":{"command":"ls"}}'
  [[ "$status" -eq 2 ]]
  [[ "$output" == *"SE-001"* ]]
}
