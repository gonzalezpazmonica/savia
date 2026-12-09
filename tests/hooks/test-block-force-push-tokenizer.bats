#!/usr/bin/env bats
# Ref: docs/rules/domain/autonomous-safety.md — HOLD de Codex sobre la PR #1775, ronda 3, P1.
#
# El parser de opciones globales de git no reconocía argumentos de shell compuestos (`-c user.name='x y'`).
# Tercera variante de la misma clase (refspec, echo canalizado, opciones entre comillas): se cierra la clase con
# un tokenizador de shell sobre la orden y sobre el texto que se pasa a sh/bash/eval/echo canalizado.
# Misma tabla de casos en el hook bash (.claude y .opencode) y en el puerto TS.
#
# PR #1775, 2026-12-08: block-force-push pasa a LISTA DE PERMITIDOS (test-block-force-push-allowlist.bats). Estas
# pruebas se quedan como regresión: lo que bloqueaba sigue bloqueando (ahora por no estar en la lista) y lo que
# pasaba con «push» en el texto (menciones, pushes fuera de la forma literal) ahora bloquea. Política nueva: los
# agentes hacen push solo con ramas literales agent/… y sin análisis de shell.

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

@test "politica nueva: solo la forma literal de la lista pasa; el resto con push bloquea" {
  expect 0 \
    "git push origin HEAD:agent/x" \
    "git push -u origin agent/x" \
    'git -C /ruta push origin agent/x'
  expect 2 \
    "git -c core.x=y push origin agent/x" \
    "git -c user.name='x y' push origin feature" \
    'git -C "/ruta con espacios" push origin agent/x' \
    "bash -c \"git -c a='b c' push origin agent/x\"" \
    "eval 'git push origin agent/x'" \
    "echo \"git -c user.name='x y' push origin agent/x\" | sh" \
    "git push --force-with-lease origin agent/x" \
    "git push origin feature/main"
}

@test "politica nueva: una mencion de push, aunque no se ejecute, tambien bloquea; sin push pasa" {
  expect 2 \
    "echo \"git -c user.name='x y' push --force origin feature\"" \
    "git commit -m \"don't push\"" \
    "git commit -m \"\$(cat <<'EOF'
it's a plain message about push
EOF
)\"" \
    "git log --oneline -n 3 # nota: push"
  expect 0 \
    "git commit -m \"\$(cat <<'EOF'
it's a plain message
EOF
)\"" \
    "git log --oneline -n 3 # nota: don't force" \
    "git -c a='b c' status"
}

# Revision independiente r1 de fix1775-r3b. P1-1: dentro de "$( ... )" el heredoc es literal y las comillas dobles
# anidadas no cierran la palabra; la forma canonica de commit/PR del frontend no puede bloquearse.
@test "r1 P1-1: heredoc dentro de comillas dobles con comillas y apostrofos pasa; la sustitucion se analiza" {
  expect 0 \
    "git commit -m \"\$(cat <<'EOF'
fix: el guard \"it's\" ok
EOF
)\"" \
    "gh pr create --body \"\$(cat <<'EOF'
Usa \"don't\" aqui
EOF
)\"" \
    'git commit -m "x `echo "it'"'"'s"` y"'
  expect 2 \
    'echo "$(git push -f origin x)"' \
    'git commit -m "$(git push --force origin x)"'
}

# P1-2: un here-string a un interprete es texto que se ejecuta.
@test "r1 P1-2: here-string a sh/bash se analiza" {
  expect 2 \
    'sh <<< "git push -f"' \
    "bash <<< 'git -c a=\"b c\" push --force origin x'" \
    'zsh <<< "git push origin :main"'
  # Politica nueva (lista de permitidos): con push en el texto solo pasa la forma literal; aqui ninguna lo es.
  expect 2 \
    'sh <<< "git push origin agent/x"' \
    'cat <<< "git push -f"'
}

# P2-1: formas que ejecutan texto sin pasar por un interprete con -c.
@test "r1 P2-1: env -S y primera palabra con sustitucion" {
  expect 2 \
    'env -S "git push -f"' \
    'env -S"git push -f"' \
    'env --split-string="git push -f"' \
    '"$(which git)" push -f' \
    '`which git` push --force'
  expect 2 \
    'env -S "git push origin agent/x"' \
    '"$(which git)" push origin agent/x'
  expect 0 \
    'env FOO=1 git status'
}

# P2-3: menciones de push en mensajes de commit. Antes el hook bash las dejaba pasar y el TS podia ser mas estricto
# (asimetria PAR-tsonly). Con la lista de permitidos la asimetria desaparece: los tres bloquean por contener «push».
@test "r1 P2-3: menciones de push en mensajes de commit bloquean igual en bash y TS (sin asimetria)" {
  expect 2 \
    'git commit -m "mención de git push --force en texto"' \
    "git commit -m \"\$(cat <<'EOF'
it's a message about git push -f
EOF
)\""
}

# Revision r1 (sobre 5ecddfe4b) P1-1: una comilla invertida literal (entre comillas simples, escapada o en el cuerpo
# de un heredoc) no es una sustitucion; no se reinterpreta como shell tras quitar las comillas.
@test "r1b P1-1: comilla invertida literal con la palabra git no bloquea" {
  local h1='cat > f <<EOF
usa \`git log\` y luego
EOF'
  local h2='cat > f <<EOF
(haz antes \`git fetch\`).
EOF'
  expect 0 \
    'grep -rn '"'"'`git'"'"' docs' \
    'echo "el carácter \` y git"' \
    "$h1" \
    "$h2"
}

@test "r1b P1-1: las sustituciones reales siguen analizandose (comillas dobles y heredoc sin comillas)" {
  local h3='cat > f <<EOF
$(git push -f origin x)
EOF'
  expect 2 \
    'echo "`git push -f`"' \
    'echo "$(git push -f origin x)"' \
    "$h3"
}

# Revision r1 (sobre 5ecddfe4b) P2-1: la sustitucion sin comillas como primera palabra y `env -iS`/`-vS`.
@test "r1b P2-1: primera palabra con sustitucion sin comillas y env con -S agrupado" {
  expect 2 \
    '$(which git) push -f' \
    '$(command -v git) push --force origin x' \
    'sudo $(echo git) push -f' \
    'X=1 $(echo git) push -f' \
    'env -iS "git push -f"' \
    'env -vS "git push -f"'
  expect 2 \
    '$(which git) push origin agent/x' \
    'env -iS "git push origin agent/x"' \
    'echo $(date) push -f'
}

# P2-4 (el hook bash falla cerrado si el analizador no se puede ejecutar) ya no aplica: el analizador de shell se
# retiro con la lista de permitidos. No hay nada que ejecutar ni que pueda fallar (el hook es una regex literal).
