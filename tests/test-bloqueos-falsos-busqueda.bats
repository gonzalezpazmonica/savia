#!/usr/bin/env bats
# Ref: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md
# Buscar o imprimir un texto no lo ejecuta. agent-git-discipline juzga la orden sin el contenido entre
# comillas de grep, rg, echo y printf cuando nada de su tubería puede ejecutarlo ni guardarlo.
# Script bajo prueba: scripts/lib/mask_inert_args.py (set -uo pipefail en el hook que lo llama).

SCRIPT=".claude/hooks/agent-git-discipline.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.." || return 1
  ROOT="$(pwd -P)"
  HOOKS_DIR="${HOOKS_DIR:-$ROOT/.claude/hooks}"
  HOOK="$HOOKS_DIR/agent-git-discipline.sh"
  export SAVIA_HOOK_PROFILE=standard
  export CLAUDE_PROJECT_DIR="$ROOT"
  T=$(mktemp -d "${BATS_TEST_TMPDIR}/busqueda-XXXXXX")
}

teardown() {
  rm -rf "$T"
  cd /
}

veredicto() {
  run bash "$HOOK" <<< "$(jq -n --arg c "$1" --arg d "$T" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}')"
}

bloquea_todas() {
  local cmd fallos=0
  for cmd in "$@"; do
    veredicto "$cmd"
    [[ "$status" -eq 2 ]] || { echo "PASA (rc=$status): $cmd"; fallos=$((fallos + 1)); }
  done
  [[ "$fallos" -eq 0 ]]
}

pasan_todas() {
  local cmd fallos=0
  for cmd in "$@"; do
    veredicto "$cmd"
    [[ "$status" -eq 0 ]] || { echo "BLOQUEA (rc=$status): $cmd -> $output"; fallos=$((fallos + 1)); }
  done
  [[ "$fallos" -eq 0 ]]
}

@test "buscar el texto de un borrado recursivo no borra nada" {
  pasan_todas \
    'grep -rnE "foo|rm -rf" .' \
    "grep -n 'x; rm -rf /tmp/x' fichero" \
    'rg -n "(rm -r |git stash)" scripts' \
    'grep -rn "a; git reset --hard" docs'
}

@test "la búsqueda pasa también encadenada y con su salida por lectores" {
  pasan_todas \
    "cd $T && grep -rnE 'foo|rm -rf' . | head -20" \
    'grep -c "a|rm -rf b" f 2>/dev/null; ls' \
    'git log --oneline | grep -E "x|rm -rf" | wc -l' \
    'echo "resumen: uno; rm -rf pendiente"' \
    "printf '%s\n' 'a && rm -r b'; git status --short" \
    'grep -rn "x|rm -rf" . ; sed -n 1,5p f'
}

@test "block: un borrado real junto a una búsqueda sigue bloqueado" {
  bloquea_todas \
    'grep "a|rm -rf" f; rm -rf x' \
    'grep x f && rm -rf x' \
    'grep x f || rm -rf x' \
    'grep x f | rm -rf x' \
    $'grep "a|b" f\nrm -rf x' \
    'grep "a|b" f & rm -rf x' \
    'grep "$(rm -rf x)" f' \
    'sudo rm -rf x' \
    'grep x f; env rm -rf x' \
    'grep x f; sudo env rm -r x' \
    'echo "a|b"; rm --recursive x' \
    'grep "a" f; git stash' \
    'grep "a|b" f; git checkout .' \
    'echo "x; y" && git reset --hard' \
    'grep "x|y" f; git clean -fd'
}

@test "block: texto que acaba ejecutado o guardado no se da por inerte" {
  bloquea_todas \
    'echo "x; rm -rf y" | bash' \
    'echo "x; rm -rf y" | sh' \
    $'echo "x; rm -rf y" |\nsh' \
    $'echo "x; rm -rf y" | # nota\nbash' \
    '{exec,} >guion.sh; echo "a; rm -rf x"' \
    "grep -o 'x; rm -rf y' f | bash" \
    'grep -o "a; rm -rf x" f > guion.sh' \
    'echo "a; rm -rf x" >> ~/.bashrc' \
    'echo "a; rm -rf x" | tee guion.sh' \
    'echo "a; rm -rf x" | cat > guion.sh' \
    'exec > guion.sh; echo "a; rm -rf x"; bash guion.sh' \
    'hash -p /bin/bash grep; grep -c "true; rm -rf x"' \
    '{ echo "a; rm -rf x"; } | sh' \
    '(echo "a; rm -rf x") | sh' \
    'if true; then echo "a; rm -rf x"; fi | sh' \
    'PATH=. grep "a; rm -rf x" f' \
    'export PATH=.; grep "a; rm -rf x" f' \
    'printf -v PATH .; grep "a; rm -rf x" f' \
    'rg --pre sh "a; rm -rf x" f' \
    'echo "a; rm -rf x" | xargs -0 sh -c' \
    'cat <<EOF | bash'$'\n''echo "a"; rm -rf x'$'\n''EOF'
}

@test "block: texto entrecomillado que un test, un descriptor, una llave o \$_ volverían a ejecutar" {
  bloquea_todas \
    "echo 'a[\$(rm -rf x)]'; [ -v 'z[_]' ]" \
    "echo 'a[\$(rm -rf x)]'; test -v 'z[_]'" \
    "echo 'a[\$(rm -rf x)]'; : {z[_]}>/dev/null" \
    "echo 'a[\$(rm -rf x)]'; : & wait -p 'z[_]' -n" \
    "printf {-v,'z[\$(rm -rf x)]'} y" \
    "rg {--pre,sh} 'a; rm -rf x' f" \
    "rg --pr? 'a; rm -rf x' f" \
    "printf 'x%n' PATH; grep 'a; rm -rf x' f" \
    'echo "true; rm -rf x"; sh -c "$_"' \
    'echo "true; rm -rf x"; sh -c "${_}"' \
    $'echo "true; rm -rf x"; sh -c "$\\\n_"' \
    'echo "true; rm -rf x"; sh -c "$BASH_COMMAND"' \
    'echo "true; rm -rf x"; sh -c "$(echo $_)"'
}

@test "las variables del entorno no impiden buscar un texto" {
  pasan_todas \
    'cd "$HOME" && grep -rn "a|rm -rf b" .' \
    'grep -n "a|rm -rf b" "$PWD/f"'
}

@test "fail-closed: lo que no se puede analizar sigue bloqueado" {
  bloquea_todas \
    'grep "a; rm -rf x' \
    "grep 'a; rm -rf x" \
    $'echo $\'a\\\'\' "; rm -rf x"' \
    'grep "a|b" $(cat lista; rm -rf x)' \
    'grep "a; rm -rf x" <(ls)'
}

@test "invalid o empty: el filtro devuelve la orden intacta ante una comilla sin cerrar o una entrada vacía" {
  run bash -c "printf '%s' 'grep \"a; rm' | python3 -I '$ROOT/scripts/lib/mask_inert_args.py'"
  [[ "$status" -eq 0 && "$output" == 'grep "a; rm' ]]
  run bash -c "printf '' | python3 -I '$ROOT/scripts/lib/mask_inert_args.py'"
  [[ "$status" -eq 0 && -z "$output" ]]
}

@test "el filtro solo toca los argumentos entre comillas de la búsqueda" {
  run bash -c "printf '%s' 'grep -n \"a|b\" f; git commit -m \"c|d\"' | python3 -I '$ROOT/scripts/lib/mask_inert_args.py'"
  [[ "$output" == 'grep -n _ f; git commit -m "c|d"' ]]
}

@test "sin el filtro, el hook juzga la orden entera" {
  local copia="$T/copia"
  mkdir -p "$copia/.claude"
  cp -r "$HOOKS_DIR" "$copia/.claude/hooks"
  run bash "$copia/.claude/hooks/agent-git-discipline.sh" <<< "$(jq -n --arg c 'grep "a|rm -rf" f' '{tool_name:"Bash",tool_input:{command:$c}}')"
  [[ "$status" -eq 2 ]]
}

@test "empty: una orden vacía o sin command no bloquea" {
  veredicto ""
  [[ "$status" -eq 0 ]]
}

@test "large boundary: un borrado al final de cientos de búsquedas se bloquea" {
  local largo="" i
  for i in $(seq 1 300); do largo+="grep 'a|rm -rf b' f; "; done
  pasan_todas "$largo"
  bloquea_todas "${largo}rm -rf x"
}

@test "nonexistent: sin el filtro en disco el hook no da la orden por inocua (block)" {
  local copia="$T/sin-filtro/.claude"
  mkdir -p "$copia"
  cp -r "$HOOKS_DIR" "$copia/hooks"
  [[ ! -e "$T/sin-filtro/scripts/lib/mask_inert_args.py" ]]
  run bash "$copia/hooks/agent-git-discipline.sh" <<< '{"tool_name":"Bash","tool_input":{"command":"grep x f; rm -rf y"}}'
  [[ "$status" -eq 2 ]]
}
