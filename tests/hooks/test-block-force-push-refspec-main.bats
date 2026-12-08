#!/usr/bin/env bats
# Ref: docs/rules/domain/autonomous-safety.md — HOLD de Codex sobre la PR #1775, P1.
#
# El respaldo (FLOOR) de block-force-push solo detectaba `origin main`; un refspec con destino main/master
# (`HEAD:main`, `x:refs/heads/main`) dentro de un echo canalizado a un intérprete se ejecuta y pasaba.
# Mismo criterio en el hook bash (.claude y .opencode) y en el puerto TS, con la misma entrada.

setup() {
  TMPDIR=$(mktemp -d)
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  RUNNER="$REPO_ROOT/tests/fixtures/se453/ts-guard-run.ts"
  TS_RUNTIME=""
  if command -v bun >/dev/null 2>&1; then
    TS_RUNTIME="bun"
  elif [[ -x "$HOME/.bun/bin/bun" ]]; then
    TS_RUNTIME="$HOME/.bun/bin/bun"
  elif node --experimental-strip-types --no-warnings -e 'await import(process.argv[1])' "$REPO_ROOT/.opencode/plugins/guards/block-force-push.ts" >/dev/null 2>&1; then
    TS_RUNTIME="node --experimental-strip-types --no-warnings"
  fi
}

teardown() { rm -rf "$TMPDIR"; }

# Código de salida del hook bash (.claude o .opencode) para una orden.
bash_code() { # hook-dir command
  jq -nc --arg c "$2" '{tool_name: "Bash", tool_input: {command: $c}}' >"$TMPDIR/in.json"
  CLAUDE_PROJECT_DIR="$REPO_ROOT" bash "$REPO_ROOT/$1/block-force-push.sh" <"$TMPDIR/in.json" >/dev/null 2>&1
  echo $?
}

ts_code() {
  SAVIA_GUARD_CMD="$1" $TS_RUNTIME "$RUNNER" "$REPO_ROOT/.opencode/plugins/guards/block-force-push.ts" blockForcePush >/dev/null 2>&1
  echo $?
}

# expect <código> <orden>...: el hook de .claude, el de .opencode y el puerto TS dan el mismo código.
expect() {
  local want="$1" c fails=""
  shift
  for c in "$@"; do
    [[ "$(bash_code .claude/hooks "$c")" == "$want" ]] || fails+="claude [$c] esperado $want"$'\n'
    [[ "$(bash_code .opencode/hooks "$c")" == "$want" ]] || fails+="opencode [$c] esperado $want"$'\n'
    if [[ -n "$TS_RUNTIME" ]]; then
      [[ "$(ts_code "$c")" == "$want" ]] || fails+="ts [$c] esperado $want"$'\n'
    elif [[ "${SAVIA_REQUIRE_TS:-}" == "1" ]]; then
      fails+="sin runtime TS y SAVIA_REQUIRE_TS=1"$'\n'
    fi
  done
  [[ -z "$fails" ]] || { printf '%s' "$fails" >&2; return 1; }
}

@test "echo canalizado a sh con refspec HEAD:main/master se bloquea" {
  expect 2 \
    "echo 'git push origin HEAD:main' | sh" \
    "echo 'git push origin HEAD:master' | sh"
}

@test "refspec con refs/heads/ y destinos main/master en echo canalizado a sh, bash o eval" {
  expect 2 \
    "echo 'git push origin x:refs/heads/main' | sh" \
    "echo 'git push origin x:refs/heads/master' | bash" \
    "echo 'git push origin +HEAD:main' | sh" \
    "echo 'git push origin refs/heads/main' | sh" \
    "echo 'git push origin HEAD:main' | eval" \
    "printf '%s\n' 'git -C /x push origin HEAD:main' | sh"
}

@test "las mismas variantes sin echo y dentro de bash -c" {
  expect 2 \
    "git push origin HEAD:main" \
    "git push origin HEAD:master" \
    "git push origin x:refs/heads/main" \
    "git push origin x:refs/heads/master" \
    'bash -c "git push origin HEAD:main"' \
    'bash -c "git push origin HEAD:master"' \
    "sh -c 'git push origin x:refs/heads/main'"
}

@test "legitimo: solo el refspec literal a una rama agent/ pasa; el resto (echo canalizado, otras ramas) bloquea" {
  expect 0 \
    "git push origin HEAD:agent/foo" \
    "git push origin 0123abc:refs/heads/agent/main-x"
  # lista de permitidos (PR #1775, 2026-12-08): un echo canalizado a sh no encaja aunque el destino sea válido.
  expect 2 \
    "echo 'git push origin HEAD:agent/foo' | sh" \
    "echo 'git push origin HEAD:feature/main' | sh" \
    "echo 'git push origin HEAD:main-fix' | sh" \
    "echo 'git push origin x:refs/heads/agent/main-x' | sh"
}
