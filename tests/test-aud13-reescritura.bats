#!/usr/bin/env bats

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TEST_DIR="$(mktemp -d)"
  mkdir "$TEST_DIR/output"
}

teardown() {
  rm -rf "$TEST_DIR"
}

@test "unrelated negated approval does not justify postponement" {
  jq -cn '{type:"assistant",message:{content:[{type:"text",text:"Lo dejamos para mañana. No hay aprobación pendiente."}]}}' > "$TEST_DIR/transcript"
  run bash -c 'jq -cn --arg t "$1" --arg s "$2" '\''{transcript_path:$t,session_id:$s}'\'' | bash "$3"' _ "$TEST_DIR/transcript" "aud13-$BASHPID" "$ROOT/.claude/hooks/postponement-judge.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision": "block"'* ]]
}

@test "malformed JSON keeps NEW_ASK L1 and emits no trimming hint" {
  export CLAUDE_PROJECT_DIR="$TEST_DIR"
  run bash "$ROOT/.claude/hooks/output-verbosity-sentinel.sh" <<< '{{broken json'
  [ "$status" -eq 0 ]
  [[ "$output" != *VERBOSITY_LEVEL:L2* ]]
  run jq -e 'select(.classification == "NEW_ASK" and .verbosity == "L1")' "$TEST_DIR/output/verbosity-telemetry.jsonl"
  [ "$status" -eq 0 ]
}

@test "valid short output still receives L2 hint" {
  export CLAUDE_PROJECT_DIR="$TEST_DIR"
  run bash "$ROOT/.claude/hooks/output-verbosity-sentinel.sh" <<< '{"tool_result":{"output":"ok"}}'
  [ "$status" -eq 0 ]
  [[ "$output" == *VERBOSITY_LEVEL:L2* ]]
  run jq -e 'select(.classification == "MECHANICAL" and .verbosity == "L2")' "$TEST_DIR/output/verbosity-telemetry.jsonl"
  [ "$status" -eq 0 ]
}
