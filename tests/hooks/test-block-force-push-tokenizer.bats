#!/usr/bin/env bats
# Ref: docs/rules/domain/autonomous-safety.md — HOLD de Codex sobre la PR #1775, ronda 3, P1.
#
# El parser de opciones globales de git no reconocía argumentos de shell compuestos (`-c user.name='x y'`).
# Tercera variante de la misma clase (refspec, echo canalizado, opciones entre comillas): se cierra la clase con
# un tokenizador de shell sobre la orden y sobre el texto que se pasa a sh/bash/eval/echo canalizado.
# Misma tabla de casos en el hook bash (.claude y .opencode) y en el puerto TS.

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

@test "caso de Codex: opciones globales con comillas dentro de echo canalizado a sh" {
  expect 2 \
    "echo \"git -c user.name='x y' push --force origin feature\" | sh" \
    "echo \"git -c user.name='x y' push --force origin feature\" | bash" \
    "echo 'git -c \"user.name=x y\" push -f origin feature' | sh" \
    "echo 'git \"-c\" \"a=b c\" push -f' | sh"
}

@test "opciones globales con espacios en valores, sin echo" {
  expect 2 \
    'git -C "/ruta con espacios" push -f' \
    "git -C '/ruta con espacios' push --force origin feature" \
    "git -c a='b c' push origin HEAD:main" \
    "git -c a='b c' --no-pager push +HEAD:agent/x" \
    "git --git-dir=/x --work-tree /y --namespace n push --mirror" \
    "git --exec-path=/z -c a=b push -fu origin x"
}

@test "bash -c, sh -c, eval y anidamiento con opciones entre comillas" {
  expect 2 \
    "bash -c \"git -c a='b c' push origin +HEAD:main\"" \
    "eval 'git push --force'" \
    "eval git push --force" \
    "eval 'git' 'push' '-f'" \
    "sh -c \"git -c 'a=b c' push --force-with-lease origin main\"" \
    "bash -c \"bash -c \\\"git -c a='b c' push -f\\\"\"" \
    "zsh -c 'git push origin :main'" \
    "echo \"git -c a='b c' push origin :main\" | sh" \
    "echo \"git -c a='b c' push --delete origin main\" | sh"
}

@test "troceo de comillas y comillas sin cerrar: fallo cerrado" {
  expect 2 \
    "g'i't push -f" \
    '"git" push --force' \
    "git push origin 'x" \
    'echo "git push' \
    "git -c a='b c push origin x"
}

@test "legitimo: pushes a ramas agent/ y opciones globales con valores compuestos pasan" {
  expect 0 \
    "git push origin HEAD:agent/x" \
    "git push -u origin agent/x" \
    "git -c core.x=y push origin agent/x" \
    "git -c user.name='x y' push origin feature" \
    'git -C "/ruta con espacios" push origin agent/x' \
    "bash -c \"git -c a='b c' push origin agent/x\"" \
    "eval 'git push origin agent/x'" \
    "echo \"git -c user.name='x y' push origin agent/x\" | sh" \
    "git push --force-with-lease origin agent/x" \
    "git push origin feature/main"
}

@test "legitimo: menciones sin ejecutar y mensajes de commit no se confunden con órdenes" {
  expect 0 \
    "echo \"git -c user.name='x y' push --force origin feature\"" \
    "git commit -m \"don't push\"" \
    "git commit -m \"\$(cat <<'EOF'
it's a plain message
EOF
)\"" \
    "git log --oneline -n 3 # nota: don't force" \
    "git -c a='b c' status"
}
