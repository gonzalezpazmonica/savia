#!/usr/bin/env bats
# AUD14: tool_input.command con tipo no string no puede evaluarse -> fallo cerrado (rc 2), con y sin jq.
# Ausente o null sigue siendo 0 (otras herramientas no llevan command; Bash sin command no ejecuta nada).

setup() {
  cd "$BATS_TEST_DIRNAME/../.."
  unset CLAUDE_TOOL_INPUT
  LIB="$PWD/.claude/hooks/lib/hook-input.sh"
}

ext() { bash -c 'source "$1"; hook_extract_command "$2"; echo "rc=$? cmd=[$HOOK_COMMAND]"' _ "$LIB" "$1"; }

@test "command array: bloquea (rc 2)" {
  run ext '{"tool_input":{"command":["ls"]}}'
  [[ "$output" == *"rc=2"* ]]
}

@test "command objeto: bloquea (rc 2)" {
  run ext '{"tool_input":{"command":{"a":1}}}'
  [[ "$output" == *"rc=2"* ]]
}

@test "command numero o booleano: bloquea (rc 2)" {
  run ext '{"tool_input":{"command":5}}'
  [[ "$output" == *"rc=2"* ]]
  run ext '{"tool_input":{"command":false}}'
  [[ "$output" == *"rc=2"* ]]
}

@test "command string: evalua" {
  run ext '{"tool_input":{"command":"ls -la"}}'
  [[ "$output" == *"rc=0 cmd=[ls -la]"* ]]
}

@test "command ausente o null: rc 0 vacio (Write/Read no llevan command)" {
  run ext '{"tool_input":{"file_path":"a"}}'
  [[ "$output" == *"rc=0 cmd=[]"* ]]
  run ext '{"tool_input":{"command":null}}'
  [[ "$output" == *"rc=0 cmd=[]"* ]]
}

@test "pr-summary-gate rechaza command no string" {
  run bash -c 'echo "{\"tool_input\":{\"command\":[\"x\"]}}" | bash .claude/hooks/pr-summary-gate.sh'
  [ "$status" -eq 2 ]
}

@test "sin jq: command no string bloquea (rc 2)" {
  d="$(mktemp -d)"; for b in bash grep sed head cat dirname; do ln -s "$(command -v $b)" "$d/$b"; done
  run env PATH="$d" "$(command -v bash)" -c 'source "$1"; hook_extract_command "$2"; echo "rc=$?"' _ "$LIB" '{"tool_input":{"command":["x"]}}'
  rm -rf "$d"
  [[ "$output" == *"rc=2"* ]]
}
