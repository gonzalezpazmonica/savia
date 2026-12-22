#!/usr/bin/env bats

# TDD cruzado de los hooks de delegación. Las salidas se comparan byte a byte.

setup() {
  RUN_TMP="$BATS_TEST_TMPDIR"
  mkdir -p "$RUN_TMP/project"
  STDOUT_FILE="$RUN_TMP/stdout"
  STDERR_FILE="$RUN_TMP/stderr"
  DELEGATION_HOOK="$BATS_TEST_DIRNAME/../../.claude/hooks/delegation-guard.sh"
  DISPATCH_HOOK="$BATS_TEST_DIRNAME/../../.claude/hooks/agent-dispatch-validate.sh"
}

invoke_hook() {
  local hook="$1" input="$2" profile="$3" depth="${4:-0}"
  HOOK_STATUS=0
  printf '%s' "$input" | env \
    CLAUDE_PROJECT_DIR="$RUN_TMP/project" \
    SAVIA_HOOK_PROFILE="$profile" \
    SAVIA_DELEGATION_DEPTH="$depth" \
    bash "$hook" >"$STDOUT_FILE" 2>"$STDERR_FILE" || HOOK_STATUS=$?
}

assert_blocked() {
  local expected="$1"
  [ "$HOOK_STATUS" -eq 2 ] || { printf 'esperaba status 2; obtuvo %s\n' "$HOOK_STATUS" >&2; return 1; }
  [ ! -s "$STDOUT_FILE" ] || { printf 'stdout inesperado: %s\n' "$(cat "$STDOUT_FILE")" >&2; return 1; }
  [ "$(cat "$STDERR_FILE")" = "$expected" ] || {
    printf 'stderr distinto. esperado: <%s>; obtenido: <%s>\n' "$expected" "$(cat "$STDERR_FILE")" >&2
    return 1
  }
}

assert_allowed() {
  [ "$HOOK_STATUS" -eq 0 ] || { printf 'esperaba status 0; obtuvo %s\n' "$HOOK_STATUS" >&2; return 1; }
  [ ! -s "$STDOUT_FILE" ] || { printf 'stdout inesperado: %s\n' "$(cat "$STDOUT_FILE")" >&2; return 1; }
  [ ! -s "$STDERR_FILE" ] || { printf 'stderr inesperado: %s\n' "$(cat "$STDERR_FILE")" >&2; return 1; }
}

@test "delegation bloquea entrada vacía en standard con mensaje exacto" {
  invoke_hook "$DELEGATION_HOOK" '' standard
  assert_blocked 'BLOCKED [Delegation Guard]: entrada vacía, no se puede evaluar la delegación (fail-closed).'
}

@test "delegation bloquea entrada vacía en strict con mensaje exacto" {
  invoke_hook "$DELEGATION_HOOK" '' strict
  assert_blocked 'BLOCKED [Delegation Guard]: entrada vacía, no se puede evaluar la delegación (fail-closed).'
}

@test "delegation bloquea JSON roto en strict con mensaje exacto" {
  invoke_hook "$DELEGATION_HOOK" '{' strict
  assert_blocked 'BLOCKED [Delegation Guard]: entrada no es JSON válido (fail-closed).'
}

@test "delegation bloquea JSON roto en standard con mensaje exacto" {
  invoke_hook "$DELEGATION_HOOK" '{' standard
  assert_blocked 'BLOCKED [Delegation Guard]: entrada no es JSON válido (fail-closed).'
}

@test "delegation bloquea JSON que no es objeto" {
  invoke_hook "$DELEGATION_HOOK" '[]' standard
  assert_blocked 'BLOCKED [Delegation Guard]: entrada JSON sin tool_name válido (fail-closed).'
}

@test "delegation bloquea JSON que no es objeto también en strict" {
  invoke_hook "$DELEGATION_HOOK" '[]' strict
  assert_blocked 'BLOCKED [Delegation Guard]: entrada JSON sin tool_name válido (fail-closed).'
}

@test "delegation bloquea tool_name ausente" {
  invoke_hook "$DELEGATION_HOOK" '{"tool_input":{}}' strict
  assert_blocked 'BLOCKED [Delegation Guard]: entrada JSON sin tool_name válido (fail-closed).'
}

@test "delegation bloquea tool_name ausente también en standard" {
  invoke_hook "$DELEGATION_HOOK" '{"tool_input":{}}' standard
  assert_blocked 'BLOCKED [Delegation Guard]: entrada JSON sin tool_name válido (fail-closed).'
}

@test "delegation bloquea tipos inesperados en tool_name" {
  for value in '7' '[]' 'null'; do
    invoke_hook "$DELEGATION_HOOK" "{\"tool_name\":$value}" standard
    assert_blocked 'BLOCKED [Delegation Guard]: entrada JSON sin tool_name válido (fail-closed).'
  done
}

@test "delegation bloquea prompt ausente en una invocación Agent" {
  invoke_hook "$DELEGATION_HOOK" '{"tool_name":"Agent","tool_input":{}}' standard
  assert_blocked 'BLOCKED [Delegation Guard]: falta tool_input.prompt en la invocación de agente (fail-closed).'
}

@test "delegation permanece desactivado entero en minimal" {
  invoke_hook "$DELEGATION_HOOK" '' minimal
  assert_allowed
}

@test "delegation permite entrada válida no delegadora sin salida" {
  invoke_hook "$DELEGATION_HOOK" '{"tool_name":"Bash"}' standard
  assert_allowed
}

@test "delegation bloquea delegación recursiva bajo perfil mal escrito" {
  invoke_hook "$DELEGATION_HOOK" '{"tool_name":"Agent","tool_input":{"prompt":"trabajo"}}' stict 1
  assert_blocked 'BLOCKED [Delegation Guard]: recursive delegation attempt (depth=1). Subagents cannot spawn further subagents.'
}

@test "dispatch bloquea entrada vacía en standard con mensaje exacto" {
  invoke_hook "$DISPATCH_HOOK" '' standard
  assert_blocked 'BLOQUEADO [Agent Dispatch]: entrada vacía o JSON ilegible, no se puede validar (fail-closed).'
}

@test "dispatch bloquea entrada vacía en strict con mensaje exacto" {
  invoke_hook "$DISPATCH_HOOK" '' strict
  assert_blocked 'BLOQUEADO [Agent Dispatch]: entrada vacía o JSON ilegible, no se puede validar (fail-closed).'
}

@test "dispatch bloquea JSON roto en strict con mensaje exacto" {
  invoke_hook "$DISPATCH_HOOK" '{' strict
  assert_blocked 'BLOQUEADO [Agent Dispatch]: entrada vacía o JSON ilegible, no se puede validar (fail-closed).'
}

@test "dispatch bloquea JSON roto en standard con mensaje exacto" {
  invoke_hook "$DISPATCH_HOOK" '{' standard
  assert_blocked 'BLOQUEADO [Agent Dispatch]: entrada vacía o JSON ilegible, no se puede validar (fail-closed).'
}

@test "dispatch bloquea JSON que no es objeto" {
  invoke_hook "$DISPATCH_HOOK" '[]' standard
  assert_blocked 'BLOQUEADO [Agent Dispatch]: entrada JSON sin tool_name válido (fail-closed).'
}

@test "dispatch bloquea JSON que no es objeto también en strict" {
  invoke_hook "$DISPATCH_HOOK" '[]' strict
  assert_blocked 'BLOQUEADO [Agent Dispatch]: entrada JSON sin tool_name válido (fail-closed).'
}

@test "dispatch bloquea tool_name ausente" {
  invoke_hook "$DISPATCH_HOOK" '{"tool_input":{}}' strict
  assert_blocked 'BLOQUEADO [Agent Dispatch]: entrada JSON sin tool_name válido (fail-closed).'
}

@test "dispatch bloquea tool_name ausente también en standard" {
  invoke_hook "$DISPATCH_HOOK" '{"tool_input":{}}' standard
  assert_blocked 'BLOQUEADO [Agent Dispatch]: entrada JSON sin tool_name válido (fail-closed).'
}

@test "dispatch bloquea tipos inesperados en tool_name" {
  for value in '7' '[]' 'null'; do
    invoke_hook "$DISPATCH_HOOK" "{\"tool_name\":$value}" standard
    assert_blocked 'BLOQUEADO [Agent Dispatch]: entrada JSON sin tool_name válido (fail-closed).'
  done
}

@test "dispatch bloquea prompt ausente en una invocación Task" {
  invoke_hook "$DISPATCH_HOOK" '{"tool_name":"Task","tool_input":{}}' strict
  assert_blocked 'BLOQUEADO [Agent Dispatch]: falta tool_input.prompt en la invocación de agente (fail-closed).'
}

@test "dispatch bloquea prompt ausente en Task también en standard" {
  invoke_hook "$DISPATCH_HOOK" '{"tool_name":"Task","tool_input":{}}' standard
  assert_blocked 'BLOQUEADO [Agent Dispatch]: falta tool_input.prompt en la invocación de agente (fail-closed).'
}

@test "dispatch bloquea prompt con tipo inesperado" {
  invoke_hook "$DISPATCH_HOOK" '{"tool_name":"Task","tool_input":{"prompt":[]}}' standard
  assert_blocked 'BLOQUEADO [Agent Dispatch]: tool_input.prompt debe ser texto (fail-closed).'
}

@test "dispatch permite prompt válido de solo lectura sin salida" {
  invoke_hook "$DISPATCH_HOOK" '{"tool_name":"Task","tool_input":{"prompt":"[read-only] revisar el estado"}}' strict
  assert_allowed
}

@test "dispatch bloquea incumplimiento bajo perfil desconocido o mal escrito" {
  invoke_hook "$DISPATCH_HOOK" '{"tool_name":"Task","tool_input":{"prompt":"create commands/nuevo.md"}}' strictt
  [ "$HOOK_STATUS" -eq 2 ] || { printf 'esperaba status 2; obtuvo %s\n' "$HOOK_STATUS" >&2; return 1; }
  [ ! -s "$STDOUT_FILE" ] || { printf 'stdout inesperado: %s\n' "$(cat "$STDOUT_FILE")" >&2; return 1; }
  grep -Fq "prompt crea commands pero no menciona campo 'name' en frontmatter." "$STDERR_FILE"
}
