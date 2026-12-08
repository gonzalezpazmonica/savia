#!/usr/bin/env bats
# tests/test-path-contain-lint-reasigna.bats — fix1795 (Codex, PR 1795, HOLD 2×P2).
# Casos de las rondas de revisión del lint de análisis de flujo, conservados como
# regresión del lint sintáctico (rediseño): cada escenario sigue siendo hallazgo si el
# borrado es un `rm -rf "$path"` directo (da igual qué comprobación, reasignación, die o
# source haya antes) y queda LIMPIO si el mismo borrado es `safe_rm_rf "$ROOT" "$path"`,
# que comprueba la contención al ejecutarse.
# Clase 1: reasignación (x=, x+=, read, for, local, declare, export, mapfile, printf -v,
#          unset, ((x++)), getopts, ${x:=}, eval, nameref, función que asigna, source).
# Clase 2: formas de corte (exit, return, continue/break, die, abort) que ya no se evalúan.

REPO="${BATS_TEST_DIRNAME}/.."
LINT="${REPO}/scripts/path-contain-lint.sh"

setup() {
  W="$(mktemp -d)"
  mkdir -p "${W}/repo/scripts/lib"
  : > "${W}/repo/scripts/path-contain.baseline"
}

teardown() {
  [[ -n "${W:-}" && -d "$W" ]] && rm -rf "$W"
}

CHK='require_contained "$ROOT" "$path" || exit 1'

# _falla CUERPO: el fichero entero es CUERPO; el lint debe marcar (a.sh, path). El mismo
# CUERPO con cada `rm -rf ` cambiado por `safe_rm_rf "$ROOT" ` debe quedar limpio.
_falla() {
  local safe="${1//rm -rf /safe_rm_rf \"\$ROOT\" }"
  printf '#!/bin/bash\n%b\n' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"*"path"* ]]
  printf '#!/bin/bash\n%b\n' "$safe" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

# ── Clase 1: reasignación ────────────────────────────────────────────────
@test "reasigna: ejemplo de Codex (path=/fuera tras la comprobación)" {
  _falla "${CHK}\npath=/fuera\nrm -rf \"\$path\""
}
@test "reasigna: x+=" {
  _falla "${CHK}\npath+=/x\nrm -rf \"\$path\""
}
@test "reasigna: x= en la misma línea que el rm" {
  _falla "${CHK}\npath=/fuera; rm -rf \"\$path\""
}
@test "reasigna: read x" {
  _falla "${CHK}\nread -r path\nrm -rf \"\$path\""
}
@test "reasigna: read con opciones y prompt" {
  _falla "${CHK}\nread -r -p 'ruta: ' path\nrm -rf \"\$path\""
}
@test "reasigna: for x in" {
  _falla "${CHK}\nfor path in /a /b; do\n  rm -rf \"\$path\"\ndone"
}
@test "reasigna: local x=" {
  _falla "f() {\n  ${CHK}\n  local path=/fuera\n  rm -rf \"\$path\"\n}"
}
@test "reasigna: declare x=" {
  _falla "${CHK}\ndeclare path=/fuera\nrm -rf \"\$path\""
}
@test "reasigna: declare -g x=" {
  _falla "${CHK}\ndeclare -g path=/fuera\nrm -rf \"\$path\""
}
@test "reasigna: export x=" {
  _falla "${CHK}\nexport path=/fuera\nrm -rf \"\$path\""
}
@test "reasigna: mapfile x" {
  _falla "${CHK}\nmapfile -t path < /tmp/l\nrm -rf \"\$path\""
}
@test "reasigna: readarray x" {
  _falla "${CHK}\nreadarray -t path < /tmp/l\nrm -rf \"\$path\""
}
@test "reasigna: printf -v x" {
  _falla "${CHK}\nprintf -v path '%s' /fuera\nrm -rf \"\$path\""
}
@test "reasigna: unset x" {
  _falla "${CHK}\nunset path\nrm -rf \"\$path\""
}
@test "reasigna: incremento aritmetico" {
  _falla "${CHK}\n(( path++ ))\nrm -rf \"\$path\""
}
@test "reasigna: getopts" {
  _falla "${CHK}\ngetopts 'a:' path\nrm -rf \"\$path\""
}
@test "reasigna: expansion con asignacion por defecto" {
  _falla "${CHK}\n: \"\${path:=/fuera}\"\nrm -rf \"\$path\""
}
@test "reasigna: eval invalida todo" {
  _falla "${CHK}\neval \"\$cmd\"\nrm -rf \"\$path\""
}
@test "reasigna: x[0]=" {
  _falla "${CHK}\npath[0]=/fuera\nrm -rf \"\$path\""
}
@test "reasigna: la reasignación en un if no libra el rm posterior" {
  _falla "${CHK}\nif [ -z \"\$q\" ]; then path=/fuera; fi\nrm -rf \"\$path\""
}
@test "reasigna: invalida también la comprobación en la misma línea" {
  _falla "require_contained \"\$ROOT\" \"\$path\" || exit 1; path=/fuera; rm -rf \"\$path\""
}

@test "reasigna (control): sin reasignación pasa (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla "${CHK}\nrm -rf \"\$path\""
}
@test "reasigna (control): reasignar OTRA variable no invalida (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla "${CHK}\nother=/x\nread -r line\nrm -rf \"\$path\""
}
@test "reasigna (control): asignar antes de la comprobación vale (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla "path=\"\$1\"\n${CHK}\nrm -rf \"\$path\""
}
@test "reasigna (control): local antes de la comprobación, en la misma función (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla "f() {\n  local path=\"\$1\"\n  require_contained \"\$ROOT\" \"\$path\" || return 1\n  rm -rf \"\$path\"\n}"
}
@test "reasigna (control): comparar la variable no es asignarla (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla "${CHK}\n[[ \"\$path\" == /x ]] && echo hi\nrm -rf \"\$path\""
}
@test "reasigna (control): re-comprobar tras reasignar vuelve a contener (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla "${CHK}\npath=/otra\n${CHK}\nrm -rf \"\$path\""
}

# ── Clase 2: die / abort ─────────────────────────────────────────────────
@test "corte: || die sin definir no cuenta" {
  _falla 'require_contained "$ROOT" "$path" || die "fuera"\nrm -rf "$path"'
}
@test "corte: || abort sin definir no cuenta" {
  _falla 'require_contained "$ROOT" "$path" || abort "fuera"\nrm -rf "$path"'
}
@test "corte: otro nombre (fatal) no cuenta aunque termine en exit" {
  _falla 'fatal() { echo "$1" >&2; exit 1; }\nrequire_contained "$ROOT" "$path" || fatal x\nrm -rf "$path"'
}
@test "corte: die definida que vuelve (return) no cuenta" {
  _falla 'die() { echo "$1" >&2; return 1; }\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: die definida que no termina en exit no cuenta" {
  _falla 'die() { echo "$1" >&2; }\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: die con exit condicional no cuenta" {
  _falla 'die() { [ -n "$Q" ] && return 0; exit 1; }\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: die con cuerpo en subshell no cuenta " {
  _falla 'die() ( exit 1 )\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: || { die; } sin definir no cuenta" {
  _falla 'require_contained "$ROOT" "$path" || { echo mal; die x; }\nrm -rf "$path"'
}
@test "corte: if ! then die sin definir no cuenta" {
  _falla 'if ! require_contained "$ROOT" "$path"; then\n  die x\nfi\nrm -rf "$path"'
}
@test "corte: die en una librería que NO se carga no cuenta" {
  printf 'die() { echo "$1" >&2; exit 1; }\n' > "${W}/repo/scripts/lib/otra.sh"
  _falla 'require_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: die definida en el mismo fichero y terminada en exit cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'die() { echo "$1" >&2; exit 1; }\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: abort definida y terminada en exit cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'abort() {\n  echo "$1" >&2\n  exit 2\n}\nrequire_contained "$ROOT" "$path" || abort x\nrm -rf "$path"'
}
@test "corte: die en una librería cargada con source cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  printf 'die() { echo "$1" >&2; exit 1; }\n' > "${W}/repo/scripts/lib/errores.sh"
  _falla 'source "$(dirname "$0")/lib/errores.sh"\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: die en una librería cargada con punto cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  printf 'die() { echo "$1" >&2; exit 1; }\n' > "${W}/repo/scripts/lib/errores.sh"
  _falla '. "$SCRIPT_DIR/lib/errores.sh"\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: exit, return en función y continue en bucle siguen contando (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'require_contained "$ROOT" "$path" || exit 1\nrm -rf "$path"'
  _falla 'f() {\n  require_contained "$ROOT" "$path" || return 1\n  rm -rf "$path"\n}'
  _falla 'for path in /a; do\n  require_contained "$ROOT" "$path" || continue\n  rm -rf "$path"\ndone'
}

# ── Ronda r1 (HOLD de la revisora): hallazgos 1 a 5 ───────────────────────
# 1. En `|| { … }` solo corta exit/die/abort como ORDEN (inicio de orden), no como argumento.
@test "r1-1: || { echo exit; } no corta (exit es argumento)" {
  _falla 'require_contained "$ROOT" "$path" || { echo exit; }\nrm -rf "$path"'
}
@test "r1-1: || { echo die; dief; } con die definida no corta" {
  _falla 'die() { exit 1; }\nrequire_contained "$ROOT" "$path" || { echo die; dief; }\nrm -rf "$path"'
}
@test "r1-1: || { echo abort; } con abort definida no corta" {
  _falla 'abort() { exit 1; }\nrequire_contained "$ROOT" "$path" || { echo abort; }\nrm -rf "$path"'
}
@test "r1-1: exit tras un salto de línea dentro del bloque no cuenta si es argumento" {
  _falla 'require_contained "$ROOT" "$path" || {\n  echo "salir: exit"\n}\nrm -rf "$path"'
}
@test "r1-1 (control): || { echo x; exit 1; } corta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'require_contained "$ROOT" "$path" || { echo x >&2; exit 1; }\nrm -rf "$path"'
}
@test "r1-1 (control): || { exit 1; } corta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'require_contained "$ROOT" "$path" || { exit 1; }\nrm -rf "$path"'
}
@test "r1-1 (control): || { echo x; die x; } con die definida corta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'die() { exit 1; }\nrequire_contained "$ROOT" "$path" || { echo x >&2; die x; }\nrm -rf "$path"'
}
@test "r1-1 (control): bloque multilínea con exit como orden corta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'require_contained "$ROOT" "$path" || {\n  echo mal >&2\n  exit 1\n}\nrm -rf "$path"'
}
@test "r1-1 (control): if ! then con exit como orden corta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'if ! require_contained "$ROOT" "$path"; then\n  echo mal\n  exit 1\nfi\nrm -rf "$path"'
}
@test "r1-1: if ! then echo exit no corta" {
  _falla 'if ! require_contained "$ROOT" "$path"; then\n  echo exit\nfi\nrm -rf "$path"'
}

# 2. Formas de asignación que se escapaban.
@test "r1-2: (( path = 0 )) con espacios reasigna" {
  _falla "${CHK}\n(( path = 0 ))\nrm -rf \"\$path\""
}
@test "r1-2: ((path+=1)) reasigna" {
  _falla "${CHK}\n((path+=1))\nrm -rf \"\$path\""
}
@test "r1-2: nameref declare -n r=path y r=/fuera reasigna" {
  _falla "declare -n r=path\n${CHK}\nr=/fuera\nrm -rf \"\$path\""
}
@test "r1-2: nameref local -n reasigna" {
  _falla "f() {\n  local -n r=path\n  ${CHK}\n  r=/fuera\n  rm -rf \"\$path\"\n}"
}
@test "r1-2 (control): let path=0 sigue marcándose" {
  _falla "${CHK}\nlet path=0\nrm -rf \"\$path\""
}
@test "r1-2 (control): aritmética sobre otra variable no invalida (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla "${CHK}\n(( n = 1 ))\nrm -rf \"\$path\""
}

# 3. Reasignación indirecta: función del fichero que asigna, o source intermedio.
@test "r1-3: llamar a una función del fichero que asigna la variable invalida" {
  _falla "reset() { path=/fuera; }\n${CHK}\nreset\nrm -rf \"\$path\""
}
@test "r1-3: un source entre la comprobación y el rm invalida" {
  printf 'path=/fuera\n' > "${W}/repo/scripts/lib/setea.sh"
  _falla "${CHK}\nsource \"\$(dirname \"\$0\")/lib/setea.sh\"\nrm -rf \"\$path\""
}
@test "r1-3: un punto (.) entre la comprobación y el rm invalida" {
  _falla "${CHK}\n. \"\$LIBX\"\nrm -rf \"\$path\""
}
@test "r1-3 (control): llamar a una función que no asigna esa variable no invalida (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla "limpia() { echo hola; }\n${CHK}\nlimpia\nrm -rf \"\$path\""
}
@test "r1-3 (control): un source ANTES de la comprobación no invalida (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla ". \"\$LIBX\"\n${CHK}\nrm -rf \"\$path\""
}

# 4. die definida DESPUÉS de usarla en el nivel superior: aún no existe al ejecutar.
@test "r1-4: die definida al final del fichero no cuenta en el nivel superior" {
  _falla 'require_contained "$ROOT" "$path" || die x\nrm -rf "$path"\ndie() { echo; exit 1; }'
}
@test "r1-4 (control): die definida antes cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'die() { echo; exit 1; }\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "r1-4 (control): die definida después pero usada dentro de una función cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla 'f() {\n  require_contained "$ROOT" "$path" || die x\n  rm -rf "$path"\n}\ndie() { echo; exit 1; }\nf'
}

# 5. Un source no resoluble puede redefinir die/abort: anula EXITERS (falla cerrado).
@test "r1-5: source no resoluble anula la die del fichero" {
  _falla 'die() { echo; exit 1; }\nsource "$LIBX"\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "r1-5 (control): source resoluble no anula la die (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  printf 'echo hola\n' > "${W}/repo/scripts/lib/otra.sh"
  _falla 'die() { echo; exit 1; }\nsource "$(dirname "$0")/lib/otra.sh"\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
