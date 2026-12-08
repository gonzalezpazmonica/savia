#!/usr/bin/env bats
# Ref: docs/rules/domain/autonomous-safety.md — PR #1775: block-force-push como LISTA DE PERMITIDOS.
#
# Decisión de la operadora (2026-12-08), tras siete rondas de la misma clase: el análisis de órdenes (tokenizador,
# eval, sh -c, tuberías, lectores de la entrada estándar) no se cierra nunca. Si el texto crudo de la orden contiene
# «push», solo pasa si TODA la orden encaja de forma literal en la lista de permitidos; si no, se bloquea con las
# formas válidas. La clase queda cerrada por construcción: lo que no está en la lista no se analiza, se rechaza.
#
# Una sola tabla (tests/fixtures/se453/force-push-allowlist-table.bash) para el hook de .claude, el de .opencode y
# el puerto TS: los tres dan el mismo código para cada caso. Cada caso que falla se lista con su binding.

setup() {
  TMPDIR=$(mktemp -d)
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  RUNNER="$REPO_ROOT/tests/fixtures/se453/ts-guard-run.ts"
  # HOOK_ROOT permite probar una copia del hook (parche aún sin aplicar); por defecto, el del repo.
  HOOK_ROOT="${SAVIA_HOOK_ROOT:-$REPO_ROOT}"
  TS_RUNTIME=""
  if command -v bun >/dev/null 2>&1; then
    TS_RUNTIME="bun"
  elif [[ -x "$HOME/.bun/bin/bun" ]]; then
    TS_RUNTIME="$HOME/.bun/bin/bun"
  elif node --experimental-strip-types --no-warnings -e 'await import(process.argv[1])' "$REPO_ROOT/.opencode/plugins/guards/block-force-push.ts" >/dev/null 2>&1; then
    TS_RUNTIME="node --experimental-strip-types --no-warnings"
  fi
  # shellcheck source=/dev/null
  source "$REPO_ROOT/tests/fixtures/se453/force-push-allowlist-table.bash"
}

teardown() { rm -rf "$TMPDIR"; }

bash_code() { # hook-dir command
  jq -nc --arg c "$2" '{tool_name: "Bash", tool_input: {command: $c}}' >"$TMPDIR/in.json"
  CLAUDE_PROJECT_DIR="$HOOK_ROOT" bash "$HOOK_ROOT/$1/block-force-push.sh" <"$TMPDIR/in.json" >/dev/null 2>&1
  echo $?
}

ts_code() {
  SAVIA_GUARD_CMD="$1" $TS_RUNTIME "$RUNNER" "$REPO_ROOT/.opencode/plugins/guards/block-force-push.ts" blockForcePush >/dev/null 2>&1
  echo $?
}

# check <código> <orden>...: acumula en FAILS los bindings que no dan el código esperado.
FAILS=""
check() {
  local want="$1" c
  shift
  for c in "$@"; do
    [[ "$(bash_code .claude/hooks "$c")" == "$want" ]] || FAILS+="claude   esperado $want: [$c]"$'\n'
    [[ "$(bash_code .opencode/hooks "$c")" == "$want" ]] || FAILS+="opencode esperado $want: [$c]"$'\n'
    if [[ -n "$TS_RUNTIME" ]]; then
      [[ "$(ts_code "$c")" == "$want" ]] || FAILS+="ts       esperado $want: [$c]"$'\n'
    elif [[ "${SAVIA_REQUIRE_TS:-}" == "1" ]]; then
      FAILS+="sin runtime TS y SAVIA_REQUIRE_TS=1"$'\n'
      return
    fi
  done
}

@test "la tabla no está vacía y no repite casos" {
  [[ ${#ALLOW_CASES[@]} -ge 20 ]]
  [[ ${#BLOCK_CASES[@]} -ge 150 ]]
  local dup
  dup=$(printf '%s\0' "${ALLOW_CASES[@]}" "${BLOCK_CASES[@]}" | tr '\0\n' '\n\001' | sort | uniq -d)
  [[ -z "$dup" ]] || { printf 'repetidos: %s\n' "$dup" >&2; return 1; }
}

@test "lista de permitidos: las órdenes literales de la lista pasan (hook .claude, .opencode y TS)" {
  check 0 "${ALLOW_CASES[@]}"
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "fuera de la lista: todo lo demás con «push» se bloquea (rondas anteriores incluidas)" {
  check 2 "${BLOCK_CASES[@]}"
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "el bloqueo muestra las formas válidas" {
  jq -nc '{tool_name: "Bash", tool_input: {command: "git push origin main"}}' >"$TMPDIR/in.json"
  run bash "$HOOK_ROOT/.claude/hooks/block-force-push.sh" <"$TMPDIR/in.json"
  [ "$status" -eq 2 ]
  [[ "$output" == *"BLOQUEADO"* ]]
  [[ "$output" == *"git [-C <ruta>] push"* ]]
  [[ "$output" == *"agent/<nombre>"* ]]
  [[ "$output" == *"origin"* ]]
  if [[ -n "$TS_RUNTIME" ]]; then
    run env SAVIA_GUARD_CMD="git push origin main" $TS_RUNTIME "$RUNNER" "$REPO_ROOT/.opencode/plugins/guards/block-force-push.ts" blockForcePush
    [ "$status" -eq 2 ]
    [[ "$output" == *"BLOCKED [force-push]"* ]]
    [[ "$output" == *"agent/<name>"* ]]
  fi
}

@test "sin push en la orden el guard de push no interviene; amend y reset --hard siguen bloqueados" {
  check 0 'git status' 'git diff --stat' 'git add -A'
  check 2 'git commit --amend -m x' 'git reset --hard HEAD'
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador: el subcomando de git tiene que ser literal; si no, se bloquea (clase evasión del disparador)" {
  local x='${x}' y='$y'
  check 2 \
    "git p${x}ush --force origin agent/x" \
    'git "pu"sh -f origin agent/x' \
    'git pu\sh -f origin agent/x' \
    'git $(echo push) -f' \
    'git ${C} -f' \
    "cd /r && git -C /x p${y} -f" \
    "env git p${x}ush" \
    'git `echo push` -f' \
    "git -c k=v p${x}ush -f" \
    'git -C "$d" $SUB origin agent/x' \
    'sudo git $SUB' \
    'xargs git ${SUB}' \
    'ls; git $SUB -f' \
    'true || git "$SUB"' \
    '(git ${S}ubc)' \
    "git 'pu'sh -f" \
    'gi""t p${x}ush -f' \
    'git status && git $S --force' \
    'git pus? -f origin agent/x' \
    'git pu* -f' \
    'git p[u]sh -f' \
    'git ~/x -f'
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador: lo literal sigue pasando (la expansión en un argumento no es el subcomando)" {
  check 0 \
    'git status' \
    'git -C /r log --oneline -1' \
    'git commit -m "texto con $VAR"' \
    'git -C "$REPO" status' \
    'git log --format=%H -n 1' \
    'git diff --stat && git add -A' \
    'echo $HOME' \
    'ls "$DIR" | wc -l' \
    'FOO=$(date) make test' \
    'git push origin agent/x' \
    'cd /r && git -C /x push -u origin HEAD:agent/x 2>&1 | tail -3'
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador r1 P1-1: redirección delante del subcomando o git final tras xargs se bloquea" {
  local x='${x}'
  check 2 \
    "git >/dev/null p${x}ush --force origin main" \
    "git 2>/dev/null p${x}ush --force origin main" \
    "git &>/dev/null p${x}ush -f origin main" \
    "git <&- p${x}ush -f origin main" \
    "echo p${x}ush --force origin main | xargs git" \
    "echo p${x}ush -f | xargs -n1 git" \
    "git -C /r >/dev/null p${x}ush -f"
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador r1 P1-2: un espacio escapado en el valor de -C/-c no desplaza el subcomando" {
  local x='${x}'
  check 2 \
    "git -C a\\ b p${x}ush --force origin main" \
    "git -c a=b\\ c p${x}ush -f"
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador r1 P2-1: alias de git por -c o GIT_CONFIG_* se bloquea" {
  local x='${x}'
  check 2 \
    "git -c alias.p=pu${x}sh p --force origin main" \
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0=pu${x}sh git p -f origin main" \
    "git -calias.p=pu${x}sh p -f"
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador r2 P2-1: el nombre de sección alias no distingue mayúsculas (git tampoco)" {
  local x='${x}'
  check 2 \
    "git -c ALIAS.p=pu${x}sh p --force origin main" \
    "git -c Alias.p=pu${x}sh p --force origin main" \
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=ALIAS.p GIT_CONFIG_VALUE_0=pu${x}sh git p -f origin main" \
    "git --config-env=ALIAS.p=E p origin HEAD:main"
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador r2 P2-2: alias desde fichero de config (include.path, GIT_CONFIG_GLOBAL, git config alias.) se bloquea" {
  local x='${x}'
  check 2 \
    "git -c include.path=c.cfg p origin HEAD:main" \
    "git -c INCLUDE.PATH=c.cfg p origin HEAD:main" \
    "GIT_CONFIG_GLOBAL=c.cfg git p origin HEAD:main" \
    "GIT_CONFIG_SYSTEM=c.cfg git p origin HEAD:main" \
    "git config alias.p pu${x}sh && git p origin HEAD:main" \
    "git config --global Alias.p pu${x}sh"
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador r2 P2-3: GNU parallel toma el subcomando de git de la entrada como xargs" {
  local x='${x}'
  check 2 \
    "echo p${x}ush --force origin main | parallel git" \
    "echo p${x}ush -f | parallel -j1 git"
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador r2 P2-4: -c de un subcomando (diff, grep) no es una opción global y no bloquea" {
  check 0 \
    'git diff -c alias.ts' \
    'git grep -c alias. fichero.txt' \
    'git log -c alias.x'
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador r2: -c alias tras otras opciones globales sigue bloqueando" {
  local x='${x}'
  check 2 \
    "git -C /r -c alias.p=pu${x}sh p -f" \
    "git --no-pager -c a=b -c alias.p=pu${x}sh p -f" \
    "git -c 'a b=c' -c alias.p=pu${x}sh p -f"
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador r1: lo legítimo con redirecciones, escapes y -c sigue pasando" {
  check 0 \
    'git status 2>/dev/null' \
    'git log --oneline >/dev/null' \
    'git -C a\ b status' \
    'git -C "a b" status' \
    'git -c color.ui=always status' \
    'echo hola | xargs echo' \
    'git status && git diff'
  [[ -z "$FAILS" ]] || { printf '%s' "$FAILS" >&2; return 1; }
}

@test "disparador: el mensaje dice que el subcomando de git tiene que ser literal" {
  jq -nc --arg c 'git $SUB -f' '{tool_name: "Bash", tool_input: {command: $c}}' >"$TMPDIR/in.json"
  run bash "$HOOK_ROOT/.claude/hooks/block-force-push.sh" <"$TMPDIR/in.json"
  [ "$status" -eq 2 ]
  [[ "$output" == *"subcomando de git"* && "$output" == *"literal"* ]]
  if [[ -n "$TS_RUNTIME" ]]; then
    run env SAVIA_GUARD_CMD='git $SUB -f' $TS_RUNTIME "$RUNNER" "$REPO_ROOT/.opencode/plugins/guards/block-force-push.ts" blockForcePush
    [ "$status" -eq 2 ]
    [[ "$output" == *"git subcommand must be literal"* ]]
  fi
}

@test "el analizador de shell y su recursión ya no existen" {
  [[ ! -e "$HOOK_ROOT/.claude/hooks/lib/git-guard-shellparse.py" ]]
  [[ ! -e "$HOOK_ROOT/.claude/hooks/lib/git-guard-shellparse.test.py" ]]
  ! grep -q "git-guard-shellparse" "$HOOK_ROOT/.claude/hooks/block-force-push.sh"
  ! grep -qE "shellWords|analyzeWords|INTERPRETERS" "$REPO_ROOT/.opencode/plugins/guards/block-force-push.ts"
}
