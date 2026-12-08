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
  expect 0 \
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
  expect 0 \
    'env -S "git push origin agent/x"' \
    '"$(which git)" push origin agent/x' \
    'env FOO=1 git status'
}

# P2-3: casos legitimos que la ronda anterior quito del test sin motivo. El hook bash los deja pasar; el respaldo
# de regex del puerto TS ya los bloqueaba en la base (asimetria previa PAR-tsonly, no un recorte de esta rama).
@test "r1 P2-3: menciones en mensajes de commit pasan en bash; asimetria TS declarada" {
  local c1='git commit -m "mención de git push --force en texto"'
  local c2="git commit -m \"\$(cat <<'EOF'
it's a message about git push -f
EOF
)\""
  [[ "$(bash_code .claude/hooks "$c1")" == 0 ]]
  [[ "$(bash_code .opencode/hooks "$c1")" == 0 ]]
  [[ "$(bash_code .claude/hooks "$c2")" == 0 ]]
  [[ "$(bash_code .opencode/hooks "$c2")" == 0 ]]
  if [[ -n "$TS_RUNTIME" ]]; then
    # PAR-tsonly: el TS puede ser mas estricto aqui (base bd986bfbf); que deje de serlo es mejora, no fallo.
    # Solo se admite 0 o 2: cualquier otro codigo (caida del runtime) rompe.
    [[ "$(ts_code "$c1")" =~ ^[02]$ ]]
    [[ "$(ts_code "$c2")" =~ ^[02]$ ]]
  fi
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
  expect 0 \
    '$(which git) push origin agent/x' \
    'env -iS "git push origin agent/x"' \
    'echo $(date) push -f'
}

# P2-4: el hook bash falla cerrado si el analizador no se puede ejecutar o falla.
fake_hooks() { # dir: copia del hook con enlaces a lib
  mkdir -p "$1/lib"
  cp "$REPO_ROOT/.claude/hooks/block-force-push.sh" "$1/"
  local f
  for f in "$REPO_ROOT"/.claude/hooks/lib/*; do ln -sf "$f" "$1/lib/$(basename "$f")"; done
}

@test "r1 P2-4: si el analizador sale con error distinto de 2, bloquea" {
  fake_hooks "$TMPDIR/h"
  rm -f "$TMPDIR/h/lib/git-guard-shellparse.py"
  printf 'import sys\nsys.exit(1)\n' >"$TMPDIR/h/lib/git-guard-shellparse.py"
  jq -nc '{tool_name: "Bash", tool_input: {command: "git status"}}' >"$TMPDIR/in.json"
  run bash "$TMPDIR/h/block-force-push.sh" <"$TMPDIR/in.json"
  [ "$status" -eq 2 ]
}

@test "r1 P2-4: sin el analizador, bloquea" {
  fake_hooks "$TMPDIR/h"
  rm -f "$TMPDIR/h/lib/git-guard-shellparse.py"
  jq -nc '{tool_name: "Bash", tool_input: {command: "git status"}}' >"$TMPDIR/in.json"
  run bash "$TMPDIR/h/block-force-push.sh" <"$TMPDIR/in.json"
  [ "$status" -eq 2 ]
}

# HOLD de Codex sobre la PR #1775, ronda 4, P1: una variable o sustitucion dentro de eval no se podia analizar.
# Un analisis estatico nunca resuelve el valor de una expansion. Regla sintactica (fallo cerrado, como safe_rm_rf
# en #1795): si el texto que un shell va a reinterpretar (eval, sh/bash/zsh -c, tuberia o here-string a un shell)
# contiene una expansion opaca ($VAR, ${..}, $(..), comillas invertidas), se bloquea sin intentar adivinarla.

@test "ronda 4: expansion opaca en el texto que reinterpreta un shell se bloquea" {
  local nl=$'\n'
  expect 2 \
    "cmd='git push --force origin feature'; eval \"\$cmd\"" \
    'eval $cmd' \
    'eval "$cmd"' \
    'eval "git push $ARGS"' \
    'eval "${cmd}"' \
    'bash -c "$x"' \
    'bash -lc "$x"' \
    'zsh -c "$x"' \
    'sh -c "$(cat f)"' \
    'sh -c "git push $(cat f)"' \
    'sh -c `cat f`' \
    'eval "$(ssh-agent)"' \
    'eval `ssh-agent`' \
    'echo "$c" | sh' \
    'echo "$c" | bash' \
    'printf "%s" "$c" | sh' \
    'echo "$(cat f)" | bash -s' \
    'echo `cat f` | sh' \
    'sh <<< "$c"' \
    "sh <<EOF${nl}\$c${nl}EOF" \
    'env -S "$c"' \
    'ssh host "$c"'
}

# Revision r1 de fix1775-r4: P1-1 (`sh -`, `bash /dev/stdin` leen la entrada estandar), P1-2 (`source <(..)` y `. <(..)`),
# P2-1 (productores distintos de echo/printf: here-string a cat/tee/cut), P2-2 (rbash, mksh, yash).

@test "r4 r1 P1-1: sh -, bash - y bash /dev/stdin con expansion opaca se bloquean" {
  expect 2 \
    'echo "$c" | sh -' \
    'echo "$c" | bash -' \
    'echo "$c" | bash /dev/stdin' \
    'echo "$c" | bash /dev/fd/0' \
    'echo "$c" | bash /proc/self/fd/0' \
    "echo 'git push -f' | sh -"
}

@test "r4 r1 P1-2: source y punto sobre sustitucion de proceso con expansion opaca se bloquean" {
  expect 2 \
    'source <(echo "$c")' \
    '. <(printf "%s" "$c")' \
    'echo "$c" | source /dev/stdin' \
    "source <(echo 'git push -f')"
}

@test "r4 r1 P1-2: source y punto de un fichero, y un punto como argumento, siguen pasando" {
  expect 0 \
    'source ./env.sh' \
    '. ./env.sh' \
    'source ~/.bashrc' \
    'git add . && echo "$MSG" | grep x' \
    'bash script.sh "$arg"'
}

@test "r4 r1 P2-1: here-string o heredoc con expansion opaca hacia un shell por una tuberia se bloquea" {
  local nl=$'\n'
  expect 2 \
    'cat <<< "$c" | sh' \
    'tee <<< "$c" | bash' \
    'cut -c1- <<< "$c" | sh' \
    "cat <<< 'git push -f' | sh" \
    "cat <<EOF | sh${nl}\$c${nl}EOF"
  expect 0 \
    'cat <<< "$c" | grep x' \
    "cat <<< 'ls' | sh"
}

@test "r4 r1 P2-2: rbash, mksh y yash son shells" {
  expect 2 \
    "rbash -c 'git push -f'" \
    "mksh -c 'git push -f'" \
    "yash -c 'git push -f'" \
    'rbash -c "$x"' \
    'echo "$c" | mksh'
}

# Revision r1 (segunda) de fix1775-r4: P1-1 (source/. que lee /dev/stdin con here-string o heredoc propio),
# P1-2 (opciones con valor y argumentos tras /dev/stdin), P2-2 (lector calculado por tuberia, no por linea).

@test "r4 r1b P1-1: source y punto que leen /dev/stdin con here-string o heredoc se analizan" {
  local nl=$'\n'
  expect 2 \
    ". /dev/stdin <<< 'git push -f'" \
    "source /dev/stdin <<< 'git push -f'" \
    'source /dev/stdin <<< "$c"' \
    'source /proc/self/fd/0 <<< "$c"' \
    ". /dev/stdin <<EOF${nl}\$c${nl}EOF"
  expect 0 \
    "source /dev/stdin <<< 'ls'" \
    'source ./env.sh <<< "$c"' \
    "source ./env.sh <<< 'git push -f'"
}

@test "r4 r1b P1-2: opciones de shell con valor y argumentos tras /dev/stdin no ocultan al lector" {
  expect 2 \
    'echo "$c" | bash -o errexit' \
    'echo "$c" | bash -o pipefail -' \
    'echo "$c" | bash -O extglob' \
    'echo "$c" | bash --rcfile x' \
    'echo "$c" | bash --init-file x' \
    'echo "$c" | bash /dev/fd/0 arg' \
    'echo "$c" | bash -- -'
  expect 0 \
    'echo "$c" | sh - arg1' \
    'echo "$c" | bash script.sh "$arg"' \
    'echo "$c" | bash -o errexit script.sh'
}

@test "r4 r1b P2-2: el lector se calcula por tuberia, no por linea" {
  expect 0 \
    'cat <<< "$x" | grep a; echo ls | sh' \
    'echo "$x" | grep a; echo ls | sh'
  expect 2 \
    'cat <<< "$x" | sh; echo ls | grep a' \
    'echo "$x" | grep a; echo "$y" | sh'
}

@test "ronda 4: formas literales y usos legitimos de variables siguen como antes" {
  local nl=$'\n'
  expect 0 \
    "eval 'git push origin agent/x'" \
    'eval "git push origin agent/x"' \
    'git push origin agent/x' \
    'git push origin "$BRANCH"' \
    'git push -u origin "$BRANCH"' \
    'echo "$MSG" | grep foo' \
    'echo "$MSG" > out.txt' \
    'bash script.sh "$arg"' \
    'bash -c "git push origin agent/x" "$0"' \
    "sh -c 'echo \$HOME'" \
    "eval 'echo \$HOME'" \
    'echo "$c" | tee log' \
    'ssh -i "$KEY" host ls' \
    "sh <<'EOF'${nl}\$c${nl}EOF"
  expect 2 \
    "eval 'git push -f'" \
    "eval 'git push origin main'" \
    'git push --force "$BRANCH"'
}
