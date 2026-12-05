#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  HOOK="$REPO_ROOT/.claude/hooks/subagent-readonly-guard.sh"
  WORKSPACE="$BATS_TEST_TMPDIR/workspace"
  FIXTURE="$BATS_TEST_TMPDIR/agents"
  mkdir -p "$WORKSPACE"
  mkdir -p "$FIXTURE"
  cat > "$FIXTURE/reader.md" <<'EOF'
---
name: reader
tools: [Read, Glob, Grep]
---
EOF
  cat > "$FIXTURE/reviewer-reviewer.md" <<'EOF'
---
name: reviewer-reviewer
tools: [Read, Glob, Grep, Write]
read_only_except: [output/reviews/*.md]
---
EOF
}

run_payload() {
  printf '%s' "$1" | CLAUDE_PROJECT_DIR="$WORKSPACE" SAVIA_AGENTS_DIR="$FIXTURE" bash "$HOOK"
}

assert_denied() {
  [[ "$output" == *'"permissionDecision"'*'"deny"'* ]]
}

@test "read-only subagent Bash denies indirect write commands" {
  local command payload
  for command in \
    'printf x | tee output.txt' \
    'printf x > output.txt' \
    "sed -i 's/a/b/' input.txt" \
    "python -c 'open(\"output.txt\", \"w\").write(\"x\")'" \
    'git config user.name worker' \
    'install -m 600 source output' \
    'cp source output' \
    'mv source output'; do
    payload="$(jq -cn --arg c "$command" '{agent_id:"a1",agent_type:"reader",tool_name:"Bash",tool_input:{command:$c}}')"
    run run_payload "$payload"
    assert_denied
  done
}

@test "read-only subagent denies each direct file-write tool" {
  local tool payload
  for tool in Write Edit MultiEdit NotebookEdit; do
    payload="$(jq -cn --arg t "$tool" '{agent_id:"a1",agent_type:"reader",tool_name:$t,tool_input:{file_path:"output.md"}}')"
    run run_payload "$payload"
    assert_denied
  done
}

@test "missing or malformed subagent identity fails closed while main session passes" {
  run run_payload '{"agent_id":"a1","tool_name":"Edit","tool_input":{"file_path":"x"}}'
  assert_denied

  run run_payload '{"agent_type":"reader","tool_name":"Bash","tool_input":{"command":'
  assert_denied

  run run_payload '{"agent_type":"reader","tool_name":"Bash","tool_input":{"command":null}}'
  assert_denied

  run run_payload '{"tool_name":"Edit","tool_input":{"file_path":"ordinary.md"}}'
  [[ "$output" == "" ]]

  run run_payload '{"tool_name":"Bash","tool_input":{"command":"printf x | tee output.txt"}}'
  [[ "$output" == "" ]]
}

@test "reviewer can write its report but not another workspace path" {
  run run_payload '{"agent_id":"r1","agent_type":"reviewer-reviewer","cwd":"'"$WORKSPACE"'","tool_name":"Write","tool_input":{"file_path":"output/reviews/result.md"}}'
  [[ "$output" == "" ]]

  run run_payload '{"agent_id":"r1","agent_type":"reviewer-reviewer","cwd":"'"$WORKSPACE"'","tool_name":"Write","tool_input":{"file_path":"output/private.md"}}'
  assert_denied
}

@test "política de la operadora (2026-12-05): tipo sin fichero pasa; el tipo lo autentica el motor, no el subagente" {
  local agent_type payload
  for agent_type in invented-worker python-developer; do
    payload="$(jq -cn --arg t "$agent_type" '{agent_id:"a1",agent_type:$t,tool_name:"Edit",tool_input:{file_path:"outside.md"}}')"
    run run_payload "$payload"
    [[ "$output" == "" ]]
  done
}
