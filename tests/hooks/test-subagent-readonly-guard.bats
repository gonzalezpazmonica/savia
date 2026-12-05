#!/usr/bin/env bats
# Tests del hook subagent-readonly-guard.sh — guard de subagentes de solo lectura (SE-146).
# Ref: docs/rules/domain/subagent-readonly-guard.md. Núcleo: .claude/hooks/lib/subagent_ro_guard.py.
# Adaptado de subagent-read-only-guard.py de davila7/claude-code-templates (MIT).
# Casos: subagente de solo lectura que escribe (denegado), con permiso de escritura (pasa), sesión principal
# (sin cambios), tipo desconocido (según la regla, fallo cerrado) y revisor con informe (solo su ruta).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="$REPO_ROOT/.claude/hooks/subagent-readonly-guard.sh"
  WS="$(cd "$(mktemp -d)" && pwd -P)"
  AG="$WS/agents"
  mkdir -p "$AG" "$WS/output/reviews" "$WS/src"
  unset SAVIA_HOOK_PROFILE
  # Agentes de prueba: solo lectura (en línea, en bloque, en mapa), escritor, revisor con informe y cabecera rota.
  printf -- '---\nname: ro-inline\ntools: [Read, Glob, Grep]\n---\ncuerpo\n' > "$AG/ro-inline.md"
  printf -- '---\nname: ro-block\ntools:\n  - Read\n  - Grep\n---\ncuerpo\n' > "$AG/ro-block.md"
  printf -- '---\nname: ro-map\ntools:\n  read: true\n  glob: true\n  bash: false\n---\ncuerpo\n' > "$AG/ro-map.md"
  printf -- '---\nname: writer\ntools: [Read, Write, Edit, Bash, Glob, Grep]\n---\ncuerpo\n' > "$AG/writer.md"
  printf -- '---\nname: bash-reviewer\ntools: [Read, Glob, Grep, Bash]\n---\ncuerpo\n' > "$AG/bash-reviewer.md"
  printf -- '---\nname: report-reviewer\ntools: [Read, Glob, Grep, Write, Edit]\nread_only_except: [output/reviews/*.md]\n---\ncuerpo\n' > "$AG/report-reviewer.md"
  printf -- '---\nname: broken\ntools:\n  - Read\n  oops no es una lista\n' > "$AG/broken.md"
  export SAVIA_AGENTS_DIR="$AG"
}

teardown() {
  [[ -n "${WS:-}" && -d "$WS" ]] && find "$WS" -mindepth 1 -delete 2>/dev/null; rmdir "$WS" 2>/dev/null || true
}

# run_raw PAYLOAD_JSON
run_raw() {
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$1" "$WS" "$HOOK"
}

# run_as AGENT_TYPE TOOL INPUT_JSON — como subagente (con agent_id)
run_as() {
  run_raw "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"$2\",\"tool_input\":$3,\"session_id\":\"s1\",\"cwd\":\"$WS\",\"agent_id\":\"a1\",\"agent_type\":\"$1\"}"
}

# run_bash AGENT_TYPE COMMAND
run_bash() {
  local cmd
  cmd=$(jq -cn --arg c "$2" '{command:$c}')
  run_as "$1" Bash "$cmd"
}

decision() { printf '%s' "$output" | jq -r '.hookSpecificOutput.permissionDecision // "pass"'; }
reason() { printf '%s' "$output" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""'; }
denied() { [ "$status" -eq 0 ]; [ "$(decision)" = "deny" ]; }
passed() { [ "$status" -eq 0 ]; [ -z "$output" ]; }

@test "target has safety flags in its first 5 lines (as CI checks) and is executable" {
  head -5 "$HOOK" | grep -q "set -uo pipefail"
  [ -x "$HOOK" ]
}

@test "registered once as PreToolUse for the write tools and Bash" {
  run jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; (.command // "") | contains("subagent-readonly-guard.sh"))) | .matcher' "$REPO_ROOT/.claude/settings.json"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | wc -l)" -eq 1 ]
  for tool in Edit Write MultiEdit NotebookEdit Bash; do
    [[ "|$output|" == *"|$tool|"* ]] || { echo "falta $tool en $output"; return 1; }
  done
}

@test "present in the dispatch table generated from settings.json" {
  grep -q "subagent-readonly-guard.sh" "$REPO_ROOT/hooks/routing-pretooluse.tsv"
  run python3 "$REPO_ROOT/scripts/dispatch-table.py" check
  [ "$status" -eq 0 ]
}

# ── Subagente de solo lectura que intenta escribir: denegado ──

@test "read-only subagent: Write denied" {
  run_as ro-inline Write "{\"file_path\":\"$WS/src/a.txt\",\"content\":\"x\"}"
  denied
  [[ "$(reason)" == *"ro-inline"* ]]
  [[ "$(reason)" == *"SE-146"* ]]
}

@test "read-only subagent: Edit, MultiEdit and NotebookEdit denied" {
  run_as ro-inline Edit "{\"file_path\":\"$WS/src/a.txt\",\"old_string\":\"a\",\"new_string\":\"b\"}"
  denied
  run_as ro-inline MultiEdit "{\"file_path\":\"$WS/src/a.txt\",\"edits\":[]}"
  denied
  run_as ro-inline NotebookEdit "{\"notebook_path\":\"$WS/src/a.ipynb\",\"new_source\":\"x\"}"
  denied
}

@test "read-only subagent: tools that only read pass" {
  run_as ro-inline Read "{\"file_path\":\"$WS/src/a.txt\"}"
  passed
  run_as ro-inline Grep '{"pattern":"x"}'
  passed
}

@test "read-only subagent: tools header read in block and map forms" {
  run_as ro-block Write "{\"file_path\":\"$WS/src/a.txt\",\"content\":\"x\"}"
  denied
  run_as ro-map Write "{\"file_path\":\"$WS/src/a.txt\",\"content\":\"x\"}"
  denied
}

@test "read-only subagent: Bash with write effect denied" {
  for cmd in 'echo x > f' 'echo x >> f' 'rm -f f' 'touch f' 'sed -i s/a/b/ f' 'tee f' 'cp a b' 'mv a b' \
             'git commit -m x' 'git add .' 'git push' 'git checkout -b x' 'git -c core.pager=sh log' \
             'git log --output=f' 'sh -c "touch x"' 'bash script.sh' 'echo $(touch x)' 'cat f | tee g' \
             'ls && rm f' 'sort -o f g' 'find . -delete' 'find . -exec rm {} +' 'FOO=1 cat f' \
             'timeout 5 rm x' 'python3 -c "open(1)"' 'curl -o f http://x' './cat f' 'cat f > /tmp/x' \
             'gh pr merge 1' 'gh pr view 1 --web' 'rg --pre ./x a' 'eval "rm f"'; do
    run_bash ro-inline "$cmd"
    [ "$status" -eq 0 ] && [ "$(decision)" = "deny" ] || { echo "no denegado: $cmd -> $output"; return 1; }
  done
}

@test "read-only subagent: Bash with only known reads passes" {
  for cmd in 'cat a.txt' 'ls -la src' 'git log --oneline -5' 'git -C /tmp diff HEAD~1' 'git status --short' \
             'grep -rn foo src | head -20' 'cat a 2>/dev/null' 'ls && cat a' 'timeout 5 git log -1' \
             'sh -c "cat a"' 'echo $(git rev-parse HEAD)' 'find . -name x' 'sort a | wc -l' \
             'gh pr view 12' 'jq .a f.json' 'for f in a b; do cat $f; done'; do
    run_bash ro-inline "$cmd"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "denegado: $cmd -> $output"; return 1; }
  done
}

@test "subagent with Bash in its header and no write tool is not read-only by the tools rule" {
  run_as bash-reviewer Write "{\"file_path\":\"$WS/src/a.txt\",\"content\":\"x\"}"
  passed
}

# ── Subagente con permiso de escritura: permitido ──

@test "writer subagent: Write, Edit and Bash with writes pass" {
  run_as writer Write "{\"file_path\":\"$WS/src/a.txt\",\"content\":\"x\"}"
  passed
  run_as writer Edit "{\"file_path\":\"$WS/src/a.txt\",\"old_string\":\"a\",\"new_string\":\"b\"}"
  passed
  run_bash writer 'rm -f f && touch g > h'
  passed
}

@test "writer from the real agents directory passes (dotnet-developer)" {
  SAVIA_AGENTS_DIR="$REPO_ROOT/.claude/agents" run_as dotnet-developer Write "{\"file_path\":\"$WS/src/a.cs\",\"content\":\"x\"}"
  passed
}

# ── Sesión principal: sin cambios ──

@test "main session without agent fields: Write, Edit and Bash pass untouched" {
  run_raw "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$WS/a\",\"content\":\"x\"},\"session_id\":\"s1\",\"cwd\":\"$WS\"}"
  passed
  run_raw "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"rm -rf x\"},\"session_id\":\"s1\",\"cwd\":\"$WS\"}"
  passed
}

@test "main session with an empty payload or unreadable JSON does not decide" {
  run_raw ''
  passed
  run_raw 'no es json'
  passed
}

# ── Tipo desconocido: según la regla ──

@test "real agents directory: judges are read-only, derived from their headers" {
  for agent in security-judge concession-judge spec-judge completeness-judge; do
    SAVIA_AGENTS_DIR="$REPO_ROOT/.claude/agents" run_as "$agent" Write "{\"file_path\":\"$WS/a\",\"content\":\"x\"}"
    [ "$status" -eq 0 ] && [ "$(decision)" = "deny" ] || { echo "$agent no denegado: $output"; return 1; }
  done
}

@test "unknown type without agent file passes (built-in or plugin agent)" {
  run_as general-purpose Write "{\"file_path\":\"$WS/src/a.txt\",\"content\":\"x\"}"
  passed
  run_as Explore Bash '{"command":"rm x"}'
  passed
}

@test "unknown type that looks like a reviewer fails closed" {
  run_as made-up-judge Write "{\"file_path\":\"$WS/src/a.txt\",\"content\":\"x\"}"
  denied
  run_as some-auditor Write "{\"file_path\":\"$WS/src/a.txt\",\"content\":\"x\"}"
  denied
  run_as some-reviewer Bash '{"command":"touch x"}'
  denied
}

@test "subagent without readable type fails closed" {
  run_raw "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$WS/a\",\"content\":\"x\"},\"cwd\":\"$WS\",\"agent_id\":\"a1\"}"
  denied
  run_raw "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$WS/a\",\"content\":\"x\"},\"cwd\":\"$WS\",\"agent_id\":\"a1\",\"agent_type\":\"\"}"
  denied
  run_raw "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$WS/a\",\"content\":\"x\"},\"cwd\":\"$WS\",\"agent_id\":\"a1\",\"agent_type\":42}"
  denied
}

@test "type with path characters or unreadable header fails closed" {
  run_as '../writer' Write "{\"file_path\":\"$WS/a\",\"content\":\"x\"}"
  denied
  run_as 'writer x' Write "{\"file_path\":\"$WS/a\",\"content\":\"x\"}"
  denied
  run_as broken Write "{\"file_path\":\"$WS/a\",\"content\":\"x\"}"
  denied
  [[ "$(reason)" == *"fallo cerrado"* ]]
}

@test "missing agents directory fails closed for a subagent" {
  SAVIA_AGENTS_DIR="$WS/no-existe" run_as writer Write "{\"file_path\":\"$WS/a\",\"content\":\"x\"}"
  denied
}

@test "malformed Bash input from a read-only subagent is denied" {
  run_as ro-inline Bash '{"cmd":"ls"}'
  denied
  run_as ro-inline Bash '"ls"'
  denied
  run_as ro-inline Bash '{"command":"ls $(("}'
  denied
}

# ── Revisor con escritura de informe: solo su ruta ──

@test "report reviewer: Write to its report path passes, elsewhere denied" {
  run_as report-reviewer Write "{\"file_path\":\"$WS/output/reviews/pr-1.md\",\"content\":\"APTO\"}"
  passed
  run_as report-reviewer Edit "{\"file_path\":\"output/reviews/pr-1.md\",\"old_string\":\"a\",\"new_string\":\"b\"}"
  passed
  run_as report-reviewer Write "{\"file_path\":\"$WS/src/a.cs\",\"content\":\"x\"}"
  denied
  [[ "$(reason)" == *"output/reviews/*.md"* ]]
  run_as report-reviewer Write "{\"file_path\":\"$WS/output/reviews/pr-1.txt\",\"content\":\"x\"}"
  denied
}

@test "report reviewer: traversal, symlinks and other tools do not escape the report path" {
  run_as report-reviewer Write "{\"file_path\":\"$WS/output/reviews/../../src/a.cs\",\"content\":\"x\"}"
  denied
  ln -s "$WS/src" "$WS/output/reviews/link"
  run_as report-reviewer Write "{\"file_path\":\"$WS/output/reviews/link/a.md\",\"content\":\"x\"}"
  denied
  run_as report-reviewer MultiEdit "{\"file_path\":\"$WS/output/reviews/pr-1.md\",\"edits\":[]}"
  denied
  run_as report-reviewer NotebookEdit "{\"notebook_path\":\"$WS/output/reviews/a.ipynb\",\"new_source\":\"x\"}"
  denied
  run_as report-reviewer Write '{"content":"x"}'
  denied
  run_bash report-reviewer 'echo APTO > output/reviews/pr-1.md'
  denied
}
