#!/usr/bin/env bats
# tests/test-path-contain-lint-reasigna.bats — fix1795 (Codex, PR 1795, HOLD 2×P2).
# Clase 1: cualquier asignación a la variable entre la comprobación y el rm invalida
#          la comprobación (x=, x+=, read, for, local, declare, export, mapfile,
#          printf -v, unset, ((x++)), getopts, ${x:=}, eval).
# Clase 2: solo cortan exit, return en función y continue/break en bucle; `die` y
#          `abort` cuentan solo si están definidas en el fichero (o en una librería
#          cargada con source) y su cuerpo termina en exit. Cualquier otro nombre, no.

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

# _falla CUERPO: el fichero entero es CUERPO; el lint debe marcar (a.sh, path).
_falla() {
  printf '#!/bin/bash\n%b\n' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"*"path"* ]]
}
_pasa() {
  printf '#!/bin/bash\n%b\n' "$1" > "${W}/repo/scripts/a.sh"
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

@test "reasigna (control): sin reasignación pasa" {
  _pasa "${CHK}\nrm -rf \"\$path\""
}
@test "reasigna (control): reasignar OTRA variable no invalida" {
  _pasa "${CHK}\nother=/x\nread -r line\nrm -rf \"\$path\""
}
@test "reasigna (control): asignar antes de la comprobación vale" {
  _pasa "path=\"\$1\"\n${CHK}\nrm -rf \"\$path\""
}
@test "reasigna (control): local antes de la comprobación, en la misma función" {
  _pasa "f() {\n  local path=\"\$1\"\n  require_contained \"\$ROOT\" \"\$path\" || return 1\n  rm -rf \"\$path\"\n}"
}
@test "reasigna (control): comparar la variable no es asignarla" {
  _pasa "${CHK}\n[[ \"\$path\" == /x ]] && echo hi\nrm -rf \"\$path\""
}
@test "reasigna (control): re-comprobar tras reasignar vuelve a contener" {
  _pasa "${CHK}\npath=/otra\n${CHK}\nrm -rf \"\$path\""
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
@test "corte: die definida en el mismo fichero y terminada en exit cuenta" {
  _pasa 'die() { echo "$1" >&2; exit 1; }\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: abort definida y terminada en exit cuenta" {
  _pasa 'abort() {\n  echo "$1" >&2\n  exit 2\n}\nrequire_contained "$ROOT" "$path" || abort x\nrm -rf "$path"'
}
@test "corte: die en una librería cargada con source cuenta" {
  printf 'die() { echo "$1" >&2; exit 1; }\n' > "${W}/repo/scripts/lib/errores.sh"
  _pasa 'source "$(dirname "$0")/lib/errores.sh"\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: die en una librería cargada con punto cuenta" {
  printf 'die() { echo "$1" >&2; exit 1; }\n' > "${W}/repo/scripts/lib/errores.sh"
  _pasa '. "$SCRIPT_DIR/lib/errores.sh"\nrequire_contained "$ROOT" "$path" || die x\nrm -rf "$path"'
}
@test "corte: exit, return en función y continue en bucle siguen contando" {
  _pasa 'require_contained "$ROOT" "$path" || exit 1\nrm -rf "$path"'
  _pasa 'f() {\n  require_contained "$ROOT" "$path" || return 1\n  rm -rf "$path"\n}'
  _pasa 'for path in /a; do\n  require_contained "$ROOT" "$path" || continue\n  rm -rf "$path"\ndone'
}
