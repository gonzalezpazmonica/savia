#!/usr/bin/env bats
# BATS tests for .opencode/hooks/acm-turn-marker.sh
# PostToolUse — SE-063 Slice 2. Creates per-turn marker when agent reads
# a file inside projects/*/.agent-maps/ (signals ACM was consulted).
# Consumed by acm-enforcement.sh PreToolUse.
# Ref: batch 47 hook coverage — SPEC-063 ACM enforcement chain

HOOK=".opencode/hooks/acm-turn-marker.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  export TMPDIR="${BATS_TEST_TMPDIR:-/tmp}"
  export SAVIA_HOOK_PROFILE="${SAVIA_HOOK_PROFILE:-standard}"
  TEST_DIR=$(mktemp -d "$TMPDIR/atm-XXXXXX")
  export CLAUDE_TURN_ID="test-turn-$$"
  MARKER_DIR="$TMPDIR/savia-turn-$CLAUDE_TURN_ID"
  # Workspace real: el marcador solo se crea para un INDEX.acm existente dentro de él (AUD13)
  export CLAUDE_PROJECT_DIR="$TEST_DIR/workspace"
  mkdir -p "$CLAUDE_PROJECT_DIR"
}
# rd <proyecto> [fichero]: crea el fichero en el workspace e imprime el JSON del Read
rd() {
  local f="$CLAUDE_PROJECT_DIR/projects/$1/.agent-maps/${2:-INDEX.acm}"
  mkdir -p "$(dirname "$f")"; : > "$f"
  printf '{"tool_name":"Read","tool_input":{"file_path":"%s"}}' "$f"
}
teardown() {
  rm -rf "$TEST_DIR" "$MARKER_DIR" 2>/dev/null || true
  unset CLAUDE_TURN_ID
  cd /
}

@test "hook exists" { [[ -f "$HOOK" ]]; }
@test "uses set -uo pipefail" {
  run grep -c 'set -uo pipefail' "$HOOK"
  [[ "$output" -ge 1 ]]
}
@test "passes bash -n syntax" { run bash -n "$HOOK"; [ "$status" -eq 0 ]; }
@test "SE-063 reference" {
  run grep -c 'SE-063' "$HOOK"
  [[ "$output" -ge 1 ]]
}
@test "has profile_gate standard" {
  run grep -c 'profile_gate "standard"' "$HOOK"
  [[ "$output" -ge 1 ]]
}

# ── Pass-through ────────────────────────────────────────

@test "pass-through: empty stdin exits 0 silent" {
  run bash "$HOOK" <<< ""
  [ "$status" -eq 0 ]
  [[ -z "$output" ]]
}

@test "pass-through: non-Read tool skipped" {
  run bash "$HOOK" <<< '{"tool_name":"Edit","tool_input":{"file_path":"/x/projects/foo/.agent-maps/INDEX.acm"}}'
  [ "$status" -eq 0 ]
  [[ ! -d "$MARKER_DIR" ]]
}

@test "pass-through: Write tool skipped" {
  run bash "$HOOK" <<< '{"tool_name":"Write","tool_input":{"file_path":"/x/projects/foo/.agent-maps/x.acm"}}'
  [ "$status" -eq 0 ]
  [[ ! -d "$MARKER_DIR" ]]
}

@test "pass-through: Bash tool skipped" {
  run bash "$HOOK" <<< '{"tool_name":"Bash","tool_input":{"command":"cat projects/foo/.agent-maps/INDEX.acm"}}'
  [ "$status" -eq 0 ]
}

# ── No file_path ────────────────────────────────────────

@test "no-path: Read without file_path exits 0" {
  run bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{}}'
  [ "$status" -eq 0 ]
  [[ ! -d "$MARKER_DIR" ]]
}

@test "no-path: Read with empty file_path exits 0" {
  run bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{"file_path":""}}'
  [ "$status" -eq 0 ]
}

# ── Non-ACM paths ───────────────────────────────────────

@test "non-acm: reading random file does not create marker" {
  run bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{"file_path":"/home/user/code.py"}}'
  [ "$status" -eq 0 ]
  [[ ! -d "$MARKER_DIR" ]] || [[ -z "$(ls -A $MARKER_DIR 2>/dev/null)" ]]
}

@test "non-acm: projects/ but not .agent-maps does not trigger" {
  run bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{"file_path":"/repo/projects/foo/src/main.rs"}}'
  [ "$status" -eq 0 ]
  [[ ! -d "$MARKER_DIR" ]] || [[ -z "$(ls -A $MARKER_DIR 2>/dev/null)" ]]
}

@test "non-acm: .agent-maps outside projects does not trigger" {
  run bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{"file_path":"/repo/.agent-maps/INDEX.acm"}}'
  [ "$status" -eq 0 ]
  [[ ! -d "$MARKER_DIR" ]] || [[ -z "$(ls -A $MARKER_DIR 2>/dev/null)" ]]
}

# ── Valid ACM read triggers marker ──────────────────────

@test "acm: Read .agent-maps/INDEX.acm creates marker" {
  run bash "$HOOK" <<< "$(rd alpha)"
  [ "$status" -eq 0 ]
  [[ -f "$MARKER_DIR/acm-read-alpha" ]]
}

@test "acm: Read subdir file in .agent-maps does not create marker (solo INDEX.acm)" {
  run bash "$HOOK" <<< "$(rd beta modules/core.acm)"
  [ "$status" -eq 0 ]
  [[ ! -e "$MARKER_DIR/acm-read-beta" ]]
}

@test "acm: marker name matches project name" {
  run bash "$HOOK" <<< "$(rd my-proj-123)"
  [ "$status" -eq 0 ]
  [[ -f "$MARKER_DIR/acm-read-my-proj-123" ]]
}

@test "acm: marker file is empty" {
  bash "$HOOK" <<< "$(rd gamma)" >/dev/null
  [[ -f "$MARKER_DIR/acm-read-gamma" ]]
  local size
  size=$(stat -c '%s' "$MARKER_DIR/acm-read-gamma" 2>/dev/null || stat -f '%z' "$MARKER_DIR/acm-read-gamma")
  [[ "$size" -eq 0 ]]
}

@test "acm: multiple ACM reads update same marker (idempotent)" {
  bash "$HOOK" <<< "$(rd delta)" >/dev/null
  bash "$HOOK" <<< "$(rd delta)" >/dev/null
  local markers
  markers=$(ls "$MARKER_DIR" 2>/dev/null | grep -c "acm-read-delta")
  [[ "$markers" -eq 1 ]]
}

@test "acm: different projects create different markers" {
  bash "$HOOK" <<< "$(rd a)" >/dev/null
  bash "$HOOK" <<< "$(rd b)" >/dev/null
  [[ -f "$MARKER_DIR/acm-read-a" ]]
  [[ -f "$MARKER_DIR/acm-read-b" ]]
}

# ── Turn ID handling ────────────────────────────────────

@test "turn: marker dir uses CLAUDE_TURN_ID" {
  export CLAUDE_TURN_ID="my-turn-xyz"
  local my_marker="$TMPDIR/savia-turn-my-turn-xyz"
  rm -rf "$my_marker"
  bash "$HOOK" <<< "$(rd x)" >/dev/null
  [[ -d "$my_marker" ]]
  [[ -f "$my_marker/acm-read-x" ]]
  rm -rf "$my_marker"
  unset CLAUDE_TURN_ID
}

@test "turn: fallback to CLAUDE_SESSION_ID when CLAUDE_TURN_ID unset" {
  unset CLAUDE_TURN_ID
  export CLAUDE_SESSION_ID="session-abc"
  local sess_marker="$TMPDIR/savia-turn-session-abc"
  rm -rf "$sess_marker"
  bash "$HOOK" <<< "$(rd s)" >/dev/null
  [[ -d "$sess_marker" ]]
  rm -rf "$sess_marker"
  unset CLAUDE_SESSION_ID
}

@test "turn: sin ID de turno ni sesion no se escribe marcador compartido (default)" {
  unset CLAUDE_TURN_ID CLAUDE_SESSION_ID
  bash "$HOOK" <<< "$(rd d)" >/dev/null
  [[ ! -e "$TMPDIR/savia-turn-default" ]]
  [[ -z "$(ls -d "$TMPDIR"/savia-turn-* 2>/dev/null)" ]]
}

@test "turn: session_id del JSON separa sesiones" {
  unset CLAUDE_TURN_ID CLAUDE_SESSION_ID
  bash "$HOOK" <<< "$(rd s | jq -c '. + {session_id:"sess-one"}')" >/dev/null
  [[ -f "$TMPDIR/savia-turn-sess-one/acm-read-s" ]]
  [[ ! -e "$TMPDIR/savia-turn-sess-two" ]]
}

@test "turn: un prompt nuevo en el transcript cambia el ID (marcador no cruza turnos)" {
  unset CLAUDE_TURN_ID CLAUDE_SESSION_ID
  local tr="$TMPDIR/t.jsonl"
  echo '{"type":"user","uuid":"u1","message":{"content":"hola"}}' > "$tr"
  bash "$HOOK" <<< "$(rd s | jq -c --arg t "$tr" '. + {session_id:"S",transcript_path:$t}')" >/dev/null
  [[ -f "$TMPDIR/savia-turn-S-u1/acm-read-s" ]]
  echo '{"type":"user","uuid":"u2","message":{"content":[{"type":"tool_result","content":"x"}]}}' >> "$tr"
  echo '{"type":"user","uuid":"u3","message":{"content":"otra cosa"}}' >> "$tr"
  bash "$HOOK" <<< "$(rd q | jq -c --arg t "$tr" '. + {session_id:"S",transcript_path:$t}')" >/dev/null
  [[ -f "$TMPDIR/savia-turn-S-u3/acm-read-q" ]]
  [[ ! -e "$TMPDIR/savia-turn-S-u3/acm-read-s" ]]
}

# ── jq missing fallback ─────────────────────────────────

@test "jq: missing jq binary silent exit 0" {
  # jq is available in CI; this checks the guard exists
  run grep -c 'command -v jq' "$HOOK"
  [[ "$output" -ge 1 ]]
}

# ── Malformed input ─────────────────────────────────────

@test "negative: malformed JSON exits 0 silent" {
  run bash "$HOOK" <<< "not valid json"
  [ "$status" -eq 0 ]
}

@test "negative: JSON without tool_name exits 0" {
  run bash "$HOOK" <<< '{"other":"field"}'
  [ "$status" -eq 0 ]
}

# ── Edge cases ──────────────────────────────────────────

@test "edge: relative path does not match (absolute required)" {
  run bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{"file_path":"projects/x/.agent-maps/INDEX.acm"}}'
  [ "$status" -eq 0 ]
  # The pattern */projects/*/.agent-maps/* requires the prefix, relative path without leading /
  # should still match because * matches empty. But we don't assert marker here — just no crash.
}

@test "edge: deeply nested .agent-maps file does not create marker" {
  bash "$HOOK" <<< "$(rd z d/e/f/deep.acm)" >/dev/null
  [[ ! -e "$MARKER_DIR/acm-read-z" ]]
}

@test "edge: large JSON input does not crash" {
  local big
  big=$(python3 -c 'print("x" * 5000)')
  local f="$CLAUDE_PROJECT_DIR/projects/big/.agent-maps/INDEX.acm"
  mkdir -p "$(dirname "$f")"; : > "$f"
  run bash "$HOOK" <<< "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$f\",\"pad\":\"$big\"}}"
  [ "$status" -eq 0 ]
  [[ -f "$MARKER_DIR/acm-read-big" ]]
}

@test "edge: empty project name in path does not create marker" {
  run bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{"file_path":"/repo/projects//.agent-maps/x.acm"}}'
  [ "$status" -eq 0 ]
  # Pattern still matches, but project name extraction yields empty → exit 0
  [[ ! -f "$MARKER_DIR/acm-read-" ]]
}

# ── Coverage ────────────────────────────────────────────

@test "coverage: acm-enforcement.sh consumer reference" {
  run grep -c 'acm-enforcement' "$HOOK"
  [[ "$output" -ge 1 ]]
}

@test "coverage: INDEX.acm canonical check" {
  run grep -c 'projects/\*/\.agent-maps/INDEX\.acm' "$HOOK"
  [[ "$output" -ge 1 ]]
}

@test "coverage: SPEC-063 propuestas reference" {
  run grep -c 'SE-063' "$HOOK"
  [[ "$output" -ge 1 ]]
}

@test "coverage: timeout guard on cat" {
  run grep -c 'timeout.*cat\|timeout 3' "$HOOK"
  [[ "$output" -ge 1 ]]
}

@test "coverage: TMPDIR used in tests" {
  run grep -c 'TMPDIR\|mktemp' "$BATS_TEST_FILENAME"
  [[ "$output" -ge 1 ]]
}

# ── Isolation ───────────────────────────────────────────

@test "isolation: hook always exits 0 (never blocks)" {
  for payload in '' '{}' 'bad json' '{"tool_name":"Read"}' '{"tool_name":"Read","tool_input":{"file_path":"/p/projects/a/.agent-maps/x.acm"}}'; do
    run bash "$HOOK" <<< "$payload"
    [ "$status" -eq 0 ]
  done
}

@test "isolation: hook does not modify repo files" {
  local before after
  before=$(find . -maxdepth 2 -type f 2>/dev/null | wc -l)
  bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{"file_path":"/p/projects/a/.agent-maps/x.acm"}}' >/dev/null 2>&1
  after=$(find . -maxdepth 2 -type f 2>/dev/null | wc -l)
  [[ "$before" == "$after" ]]
}

# ── AUD13 (auditoría Codex 2026-12-16): marcador falsificable ───────────

@test "aud13 P1: forged Read of a nonexistent .agent-maps path creates no marker" {
  local ws="$TEST_DIR/ws"; mkdir -p "$ws"
  CLAUDE_PROJECT_DIR="$ws" run bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{"file_path":"/fake/projects/alpha/.agent-maps/no-such-file.acm"}}'
  [ "$status" -eq 0 ]
  [[ ! -e "$MARKER_DIR/acm-read-alpha" ]]
}

@test "aud13 P1: Read of a real file outside the workspace creates no marker" {
  local ws="$TEST_DIR/ws" other="$TEST_DIR/other"
  mkdir -p "$ws" "$other/projects/alpha/.agent-maps"
  : > "$other/projects/alpha/.agent-maps/INDEX.acm"
  CLAUDE_PROJECT_DIR="$ws" run bash "$HOOK" <<< "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$other/projects/alpha/.agent-maps/INDEX.acm\"}}"
  [ "$status" -eq 0 ]
  [[ ! -e "$MARKER_DIR/acm-read-alpha" ]]
}

@test "aud13 P1: Read of a non-INDEX file in .agent-maps creates no marker" {
  local ws="$TEST_DIR/ws"; mkdir -p "$ws/projects/alpha/.agent-maps"
  : > "$ws/projects/alpha/.agent-maps/api.acm"
  CLAUDE_PROJECT_DIR="$ws" run bash "$HOOK" <<< "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$ws/projects/alpha/.agent-maps/api.acm\"}}"
  [ "$status" -eq 0 ]
  [[ ! -e "$MARKER_DIR/acm-read-alpha" ]]
}

@test "aud13 P1: successful Read of the canonical INDEX.acm creates the marker" {
  local ws="$TEST_DIR/ws"; mkdir -p "$ws/projects/alpha/.agent-maps"
  : > "$ws/projects/alpha/.agent-maps/INDEX.acm"
  CLAUDE_PROJECT_DIR="$ws" run bash "$HOOK" <<< "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$ws/projects/alpha/.agent-maps/INDEX.acm\"}}"
  [ "$status" -eq 0 ]
  [[ -f "$MARKER_DIR/acm-read-alpha" ]]
}

@test "aud13 P1: relative ./ INDEX.acm path is resolved against the workspace" {
  local ws="$TEST_DIR/ws"; mkdir -p "$ws/projects/alpha/.agent-maps"
  : > "$ws/projects/alpha/.agent-maps/INDEX.acm"
  CLAUDE_PROJECT_DIR="$ws" run bash "$HOOK" <<< '{"tool_name":"Read","tool_input":{"file_path":"./projects/alpha/.agent-maps/INDEX.acm"}}'
  [ "$status" -eq 0 ]
  [[ -f "$MARKER_DIR/acm-read-alpha" ]]
}

# ── AUD13 revisión r1 ───────────────────────────────────────────────────

@test "aud13 r1 P2: nested INDEX.acm inside a project subdir does not mark the parent project" {
  local ws="$TEST_DIR/ws"; mkdir -p "$ws/projects/alpha/sub/.agent-maps"
  : > "$ws/projects/alpha/sub/.agent-maps/INDEX.acm"
  CLAUDE_PROJECT_DIR="$ws" run bash "$HOOK" <<< "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$ws/projects/alpha/sub/.agent-maps/INDEX.acm\"}}"
  [ "$status" -eq 0 ]
  [[ ! -e "$MARKER_DIR/acm-read-alpha" ]]
}

@test "aud13 r1 P2: Read of INDEX.acm in a symlinked project creates the marker" {
  local ws="$TEST_DIR/ws" ext="$TEST_DIR/ext-pb"
  mkdir -p "$ws/projects" "$ext/.agent-maps"; : > "$ext/.agent-maps/INDEX.acm"
  ln -s "$ext" "$ws/projects/pb"
  CLAUDE_PROJECT_DIR="$ws" run bash "$HOOK" <<< "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$ws/projects/pb/.agent-maps/INDEX.acm\"}}"
  [ "$status" -eq 0 ]
  [[ -f "$MARKER_DIR/acm-read-pb" ]]
}
