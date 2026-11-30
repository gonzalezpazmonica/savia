#!/usr/bin/env bats
# tests/test-se145-agent-description-trigger.bats
# SE-145 (cierre, enmienda 2026-12-01): la description de cada agente dice
# CUÁNDO usarlo, con el mismo criterio que SE-209 aplica a las skills.
# Ref: docs/specs/SE-145-description-trap-fix.spec.md
# Ref: docs/rules/domain/skill-template-protocol.md (Description Protocol, SE-209)

CHECKER="scripts/agent-description-trigger-check.py"

setup() {
  ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"
  cd "$ROOT"
  TMPDIR_TEST="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMPDIR_TEST"
}

make_agent() {
  local dir="$1" name="$2" desc_block="$3"
  mkdir -p "$dir"
  printf -- '---\nname: %s\n%s\nmodel: mid\n---\n\n# %s\n\nbody\n' \
    "$name" "$desc_block" "$name" > "$dir/$name.md"
}

@test "SE-145: checker exists and declares its purpose" {
  [ -f "$CHECKER" ]
  grep -q "SE-145" "$CHECKER"
}

@test "SE-145: agent with 'Usar cuando' passes" {
  make_agent "$TMPDIR_TEST/a" ok-agent 'description: "Revisa X. Usar cuando se cierra un sprint."'
  run python3 "$CHECKER" "$TMPDIR_TEST/a"
  [ "$status" -eq 0 ]
}

@test "SE-145: agent whose description only says what it does fails" {
  make_agent "$TMPDIR_TEST/b" bad-agent 'description: "Code Review Court judge — logic, tests, edge cases"'
  run python3 "$CHECKER" "$TMPDIR_TEST/b"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bad-agent"* ]]
}

@test "SE-145: folded block description (>) is parsed, not just the first line" {
  make_agent "$TMPDIR_TEST/c" folded-agent $'description: >\n  Analiza cosas con mucho detalle.\n  Usar PROACTIVELY cuando hay dudas.'
  run python3 "$CHECKER" "$TMPDIR_TEST/c"
  [ "$status" -eq 0 ]
}

@test "SE-145: 'User' inside a word is not a trigger (whole words only)" {
  make_agent "$TMPDIR_TEST/d" user-agent 'description: "Gestiona perfiles de User y housekeeping."'
  run python3 "$CHECKER" "$TMPDIR_TEST/d"
  [ "$status" -eq 1 ]
}

@test "SE-145: agent without description fails" {
  mkdir -p "$TMPDIR_TEST/e"
  printf -- '---\nname: nodesc\n---\n\n# nodesc\n' > "$TMPDIR_TEST/e/nodesc.md"
  run python3 "$CHECKER" "$TMPDIR_TEST/e"
  [ "$status" -eq 1 ]
  [[ "$output" == *"nodesc"* ]]
}

@test "SE-145: missing directory is an error, not a silent pass" {
  run python3 "$CHECKER" "$TMPDIR_TEST/no-such-dir"
  [ "$status" -eq 2 ]
}

@test "SE-145: every .claude/agents description has a trigger (integration)" {
  run python3 "$CHECKER" .claude/agents
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "SE-145: every .opencode/agents description has a trigger (integration)" {
  run python3 "$CHECKER" .opencode/agents
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "SE-145: agents present in both frontends share the same description" {
  run python3 "$CHECKER" --parity .claude/agents .opencode/agents
  echo "$output"
  [ "$status" -eq 0 ]
}
