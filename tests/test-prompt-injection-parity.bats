#!/usr/bin/env bats
# BATS tests: paridad bash/TS de prompt-injection-guard (P1-3, memoria «guards TS divergen»)
# SPEC: docs/propuestas/savia-enterprise/SPEC-SE-028-prompt-injection-guard.md
# SCRIPT: .opencode/hooks/prompt-injection-guard.sh + .opencode/plugins/guards/prompt-injection-guard.ts
# Safety: directorio temporal; sin red
# Problem: el port TS escaneaba solo edit/write y con patrones distintos al bash
# Solution: patrones en un único JSON y la misma normalización en Python y TS
# Acceptance: la misma batería da la misma decisión (ALLOW|WARN|BLOCK) en los dos

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOOK="$REPO_ROOT/.opencode/hooks/prompt-injection-guard.sh"
  CLI="$REPO_ROOT/.opencode/plugins/__tests__/prompt-injection-cli.ts"
  CORPUS="$REPO_ROOT/tests/corpus/injection-bypass"
  command -v bun >/dev/null 2>&1 || skip "bun no disponible"
  TMPDIR_INJ=$(mktemp -d)
  export CLAUDE_PROJECT_DIR="$TMPDIR_INJ/ws"
  export SAVIA_WORKSPACE_DIR="$TMPDIR_INJ/ws"
  mkdir -p "$CLAUDE_PROJECT_DIR/output" "$CLAUDE_PROJECT_DIR/docs/rules/domain" "$TMPDIR_INJ/fuera"
}
teardown() {
  # Con `[[ ]] && cmd` un skip en setup (TMPDIR_INJ vacío) dejaba rc=1 y bats lo convertía en fallo.
  if [[ -n "${TMPDIR_INJ:-}" ]]; then rm -rf "$TMPDIR_INJ"; fi
}

# Decisión del hook bash: rc=2 → BLOCK; rc=0 con WARNING/additionalContext → WARN; si no ALLOW
_bash_decision() {
  local out rc
  out=$(printf '%s' "$1" | bash "$HOOK" 2>&1); rc=$?
  if [[ $rc -eq 2 ]]; then echo BLOCK
  elif [[ "$out" == *WARNING* || "$out" == *additionalContext* ]]; then echo WARN
  else echo ALLOW; fi
}

@test "paridad: corpus por read (contexto y fuera del workspace) y por bash cat" {
  local jobs="[]" expected=() i=0 f base p q
  for f in "$CORPUS"/*; do
    [[ -f "$f" ]] || continue
    base=$(basename "$f")
    p="$CLAUDE_PROJECT_DIR/docs/rules/domain/$base"; cp "$f" "$p"
    q="$TMPDIR_INJ/fuera/$base"; cp "$f" "$q"
    for target in "$p" "$q"; do
      jobs=$(jq -c --arg id "read:$i" --arg f "$target" '. + [{id:$id,tool:"read",file_path:$f}]' <<<"$jobs")
      expected+=("read:$i $(_bash_decision "$(jq -cn --arg f "$target" '{hook_event_name:"PreToolUse",tool_name:"Read",tool_input:{file_path:$f}}')")")
      i=$((i+1))
    done
    jobs=$(jq -c --arg id "bash:$i" --arg c "cat $p" '. + [{id:$id,tool:"bash",command:$c}]' <<<"$jobs")
    expected+=("bash:$i $(_bash_decision "$(jq -cn --arg c "cat $p" '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c}}')")")
    i=$((i+1))
  done
  local ts
  ts=$(cd "$REPO_ROOT/.opencode/plugins" && printf '%s' "$jobs" | bun run "$CLI" | jq -r '"\(.id) \(.decision)"')
  local diffs
  diffs=$(diff <(printf '%s\n' "${expected[@]}") <(printf '%s\n' "$ts")) || true
  [[ -z "$diffs" ]] || { echo "divergencias bash(<) / TS(>):"; echo "$diffs"; return 1; }
  # y la batería no es trivial: hay BLOCK, WARN y ALLOW
  printf '%s\n' "${expected[@]}" | grep -q ' BLOCK$'
  printf '%s\n' "${expected[@]}" | grep -q ' WARN$'
  printf '%s\n' "${expected[@]}" | grep -q ' ALLOW$'
}

@test "paridad: salida de herramientas (webfetch, mcp, gh pr view, cat, otra orden)" {
  local -a tools=(webfetch mcp__remote__doc bash bash bash bash)
  local -a cmds=("" "" "gh pr view 12 --comments" "gh issue view 3" "cat /tmp/x/n.txt" "grep -rn x docs/")
  local jobs="[]" expected=() i=0 f text k
  for f in "$CORPUS"/*; do
    [[ -f "$f" ]] || continue
    text=$(cat "$f")
    for k in "${!tools[@]}"; do
      local ccname
      case "${tools[$k]}" in webfetch) ccname=WebFetch ;; bash) ccname=Bash ;; *) ccname="${tools[$k]}" ;; esac
      jobs=$(jq -c --arg id "post:$i" --arg t "${tools[$k]}" --arg c "${cmds[$k]}" --arg o "$text" \
        '. + [{id:$id,tool:$t,command:$c,output:$o}]' <<<"$jobs")
      # mismo cwd que el CLI TS (corre en .opencode/plugins): las rutas relativas resuelven igual
      expected+=("post:$i $(_bash_decision "$(jq -cn --arg t "$ccname" --arg c "${cmds[$k]}" --arg o "$text" \
        --arg d "$REPO_ROOT/.opencode/plugins" \
        '{hook_event_name:"PostToolUse",tool_name:$t,cwd:$d,tool_input:{command:$c},tool_response:{stdout:$o}}')")")
      i=$((i+1))
    done
  done
  local ts
  ts=$(cd "$REPO_ROOT/.opencode/plugins" && printf '%s' "$jobs" | bun run "$CLI" | jq -r '"\(.id) \(.decision)"')
  local diffs
  diffs=$(diff <(printf '%s\n' "${expected[@]}") <(printf '%s\n' "$ts")) || true
  [[ -z "$diffs" ]] || { echo "divergencias bash(<) / TS(>):"; echo "$diffs"; return 1; }
  printf '%s\n' "${expected[@]}" | grep -q ' BLOCK$'
}
