#!/usr/bin/env bats
# Latency ratchet (scripts/ci-extended-checks.sh check 9, SLA 20 ms): the
# common path of these hooks must not fork external processes. Running with an
# empty PATH makes any fork (cat, dirname, git...) surface as a failure or as
# "command not found" on stderr.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  export EMPTY_BIN="$BATS_TEST_TMPDIR/empty-bin"
  mkdir -p "$EMPTY_BIN"
  export BASH_BIN="$(command -v bash)"
}

@test "memory-auto-capture: non Edit/Write tool exits without forking" {
  run env -i PATH="$EMPTY_BIN" HOME="$BATS_TEST_TMPDIR" TOOL_NAME=Read \
    "$BASH_BIN" .claude/hooks/memory-auto-capture.sh </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "memory-auto-capture: no TOOL_NAME exits without forking (bench input)" {
  run env -i PATH="$EMPTY_BIN" HOME="$BATS_TEST_TMPDIR" \
    "$BASH_BIN" .claude/hooks/memory-auto-capture.sh </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "memory-auto-capture: negative - Edit still proceeds past the early exit" {
  run env -i PATH="$EMPTY_BIN" HOME="$BATS_TEST_TMPDIR" TOOL_NAME=Edit \
    CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/nows" \
    "$BASH_BIN" .claude/hooks/memory-auto-capture.sh </dev/null
  # Reaches savia-env.sh (forks git/dirname): with an empty PATH it must
  # not take the silent early-exit path.
  [ -n "$output" ] || [ "$status" -ne 0 ]
}

@test "session-end-snapshot: drain and root resolution without forking" {
  run env -i PATH="$EMPTY_BIN" HOME="$BATS_TEST_TMPDIR" \
    "$BASH_BIN" .claude/hooks/session-end-snapshot.sh <<<'{"hook_event_name":"Stop"}'
  [ "$status" -eq 0 ]
  [[ "$output" != *"command not found"* ]]
}

@test "session-end-snapshot: focal save runs once per session end" {
  run grep -c 'focal-switch.sh' .claude/hooks/session-end-snapshot.sh
  [ "$output" -eq 1 ]
}

# task-lifecycle.sh: the bench sends a Bash event (no hook_event_name). Without
# an event there is nothing to log, so it must return before savia-env.sh, jq
# and otel-emit.sh (main 51d54eb6 went red at 204 ms on that path).
@test "task-lifecycle: bench input exits without forking" {
  run env -i PATH="$EMPTY_BIN" HOME="$BATS_TEST_TMPDIR" \
    CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/ws" \
    "$BASH_BIN" .claude/hooks/task-lifecycle.sh \
    <<<'{"tool_name":"Bash","tool_input":{"command":"ls"},"session_id":"bench"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$BATS_TEST_TMPDIR/ws/output" ]
}

@test "task-lifecycle: negative - TaskCreated still proceeds past the early exit" {
  run env -i PATH="$EMPTY_BIN" HOME="$BATS_TEST_TMPDIR" \
    CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/ws" \
    "$BASH_BIN" .claude/hooks/task-lifecycle.sh \
    <<<'{"hook_event_name":"TaskCreated","task_id":"t","task_subject":"x"}'
  # Reaches savia-env.sh/jq: with an empty PATH it must not take the silent path.
  [ -n "$output" ] || [ "$status" -ne 0 ]
}

# Un comando que solo cita el texto hook_event_name (sin comillas) no es un
# evento: la guarda textual lo descarta antes de savia-env.sh y jq. Mata el
# mutante T09 (guarda sin comillas), que deja pasar la entrada y fork-ea.
@test "task-lifecycle: text hook_event_name without quotes exits without forking" {
  run env -i PATH="$EMPTY_BIN" HOME="$BATS_TEST_TMPDIR" \
    CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/ws" \
    "$BASH_BIN" .claude/hooks/task-lifecycle.sh \
    <<<'{"tool_name":"Bash","tool_input":{"command":"grep -n hook_event_name f"}}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$BATS_TEST_TMPDIR/ws/output" ]
}
