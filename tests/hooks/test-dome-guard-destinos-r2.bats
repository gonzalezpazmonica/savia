#!/usr/bin/env bats
# Guard de cúpulas, hallazgos B1, B2 y N1 de la revisión. Pasa solo con el parche del guard aplicado;
# el parche de CI que añade test-dome-guard-destinos.bats añade también esta suite.
# Ref: docs/specs/SE-436-savia-space-projects-and-domes.spec.md (§5, DUAL_BINDING)

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  CLI="$REPO_ROOT/scripts/opencode-plugin/savia-gates/__tests__/dome-guard-cli.ts"
  TS_RUNTIME=""
  if command -v bun >/dev/null 2>&1; then
    TS_RUNTIME="bun"
  elif [[ -x "$HOME/.bun/bin/bun" ]]; then
    TS_RUNTIME="$HOME/.bun/bin/bun"
  elif node --experimental-strip-types --no-warnings -e '' >/dev/null 2>&1; then
    TS_RUNTIME="node --experimental-strip-types --no-warnings"
  fi
  unset SAVIA_DOME_GUARD SAVIA_GATES_PIN SAVIA_SPACE_DOMES_FILE SAVIA_HOOK_PROFILE
  WS="$(cd "$(mktemp -d)" && pwd -P)"
  mkdir -p "$WS/projects/savia-vaults" "$WS/vaults/gallinero" "$WS/src" "$WS/home/notas"
  export SAVIA_DOME_READ_DIR="$WS/.dome-read"
  # Una cúpula en el workspace y otra bajo HOME, para `~` y `$HOME`.
  export HOME_REAL="$HOME"
  printf '{"version":1,"domes":{"gallinero":{"path":"%s/vaults/gallinero","confidentiality":"N2"},"notas":{"path":"%s/home/notas","confidentiality":"N1"}}}' \
    "$WS" "$WS" > "$WS/projects/savia-vaults/savia-vaults.domes.json"
}

teardown() {
  [[ -n "${WS:-}" && -d "$WS" ]] && find "$WS" -mindepth 1 -delete 2>/dev/null; rmdir "$WS" 2>/dev/null || true
}

# expect DECISION COMMAND...: cada orden debe dar DECISION en los dos bindings; lista las que no.
expect() {
  local want="$1" cmd payload out b t bad=0
  shift
  for cmd in "$@"; do
    payload=$(jq -cn --arg c "$cmd" --arg w "$WS" \
      '{hook_event_name:"PreToolUse",tool_name:"bash",tool_input:{command:$c},session_id:"s1",cwd:$w,dome_context:{cloud:false}}')
    out=$(printf '%s' "$payload" | HOME="$WS/home" CLAUDE_PROJECT_DIR="$WS" bash "$HOOK")
    b=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // empty')
    b="${b:-pass}"
    t="$b"
    if [[ -n "$TS_RUNTIME" ]]; then
      t=$(printf '%s' "$payload" | HOME="$WS/home" $TS_RUNTIME "$CLI" --root "$WS" | jq -r '.decision')
    fi
    [[ "$b" == "$want" && "$t" == "$want" ]] || { echo "esperado=$want bash=$b ts=$t :: $cmd"; bad=1; }
  done
  return "$bad"
}

@test "single quotes inside a shell -c or eval do not make an expanded variable readable" {
  expect ask "bash -c \"sort -o '\$f' src/a\"" "bash -c \"tee '\$f'\"" "sh -c \"echo x > '\$f'\"" \
    "bash -c \"cp src/a '\$f'\"" "bash -c \"rm '\$f'\"" "eval \"tee '\$f'\"" "bash -c \"tee '\${f}'\"" \
    "bash -c \"tee '\$(echo z)'\"" "bash -c \"tee '\$1'\"" "bash -c \"sort -o'\$f' src/a\"" \
    'bash -c "tee \\$f"' "sh -c \"bash -c \\\"tee '\$f'\\\"\"" "bash -c \"tee '\$HOME/notas/a'\"" \
    "bash -c \"tee 'src/\$f'\""
  expect pass "bash -c \"sort '\$f'\"" "eval \"echo '\$f'\"" "bash -c \"cat '\$f' > src/out\"" \
    "bash -c \"tee '\$HOME/x'\"" "bash -c \"grep '\$f' src/a\""
}

@test "after an unreadable cd, deleting, moving, wrapped writes and git changes on relative paths ask" {
  expect ask 'cd "$d" && rm a' 'cd "$d" && rm -f a b' 'cd "$d" && mv a b' 'cd "$d" && timeout 5 tee a' \
    'cd "$d" && git rm a' 'cd "$d" && git checkout -- a' 'cd "$d" && nice -n 5 mv a b' 'pushd "$d"; rm -r .' \
    'cd "$d" && ls | xargs rm' 'cd "$d" && find . -delete' 'cd "$d" && find -delete' \
    'cd "$d" && git -C src commit -m x' 'cd "$d" && env A=1 cp src/a b' \
    'cd "$d" && timeout -s KILL 5 tee a' 'cd "$d" && xargs -a /nonexistent/l rm'
  expect pass 'cd "$d" && rm /nonexistent/x' 'cd "$d" && rm -f /nonexistent/x' 'cd "$d" && git status' \
    'cd "$d" && git log --oneline' 'cd "$d" && timeout 5 grep x a' 'cd "$d" && git -C /nonexistent commit -m x' \
    'cd src && rm /nonexistent/x' 'cd "$d" && chmod 600 /nonexistent/x' 'cd "$d" && find /nonexistent -delete' \
    'cd "$d" && timeout 5 tee /nonexistent/x'
}

@test "a redirection attached to a directory change is checked" {
  expect ask 'cd src > "$f"' 'pushd src >> "$f"' 'popd > "$f"' 'cd src > vaults/gallinero/a' \
    'cd vaults/gallinero' 'cd vaults/gallinero > /dev/null'
  expect pass 'cd src > /dev/null' 'popd > src/out'
}
