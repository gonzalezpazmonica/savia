#!/usr/bin/env bats
# Ref: scripts/lib/uint.sh, scripts/court-review.sh, scripts/coherence-court.sh
# L1 (evaluación aritmética de bash con entrada externa): una sola biblioteca
# valida los enteros antes de cualquier contexto aritmético. $(( )), (( )) y
# [[ -gt ]] evalúan subíndices, así que "HOME[$(cmd)]" ejecutaría cmd; bash lee
# "010" como octal y envuelve en 64 bits sin aviso. Ningún rechazo ejecuta nada.

setup() {
  export TMPDIR="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  ROOT_REAL="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LIB="$ROOT_REAL/scripts/lib/uint.sh"
  MARK="$TMPDIR/pwned"
  PAYLOAD="HOME[\$(touch $MARK)]"
}

# _check VALUE MAX [RC] — llama a require_uint en un bash limpio.
_check() {
  run bash -c 'source "$1" || exit 99; require_uint N "$2" "$3" ${4:+"$4"}; echo "ACEPTADO $2"' \
    _ "$LIB" "$@"
}

_assert_rejected() {
  _check "$1" "${2:-100}"
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR: N "* ]]
  [[ "$output" != *ACEPTADO* ]]
  [ ! -e "$MARK" ]
}

@test "la biblioteca existe y define require_uint" {
  [ -f "$LIB" ]
  run bash -c 'source "$1" && declare -F require_uint' _ "$LIB"
  [ "$status" -eq 0 ]
}

@test "rechaza vacío" { _assert_rejected ""; }
@test "rechaza inyección por subíndice sin ejecutarla" { _assert_rejected "$PAYLOAD"; }
@test "rechaza notación científica 1e3" { _assert_rejected "1e3"; }
@test "rechaza negativo -1" { _assert_rejected "-1"; }
@test "rechaza signo +1" { _assert_rejected "+1"; }
@test "rechaza cero a la izquierda 010 (octal)" { _assert_rejected "010"; }
@test "rechaza hexadecimal 0x10" { _assert_rejected "0x10"; }
@test "rechaza espacio delante" { _assert_rejected " 1"; }
@test "rechaza espacio detrás" { _assert_rejected "1 "; }
@test "rechaza espacio en medio" { _assert_rejected "1 2"; }
@test "rechaza salto de línea" { _assert_rejected $'1\n2'; }

@test "rechaza un valor por encima del tope con el mensaje de rango" {
  _assert_rejected "101" 100
  [[ "$output" == *"ERROR: N out of range 0-100: '101'"* ]]
}

@test "rechaza 7 cifras aunque el tope sea mayor" {
  _assert_rejected "1000000" 9999999
  [[ "$output" == *"without leading zeros"* ]]
}

@test "mensaje de formato idéntico al contrato previo" {
  _check "1e3" 100
  [[ "$output" == *"ERROR: N must be an integer 0-100 without leading zeros: '1e3'"* ]]
}

@test "acepta 0" {
  _check "0" 100
  [ "$status" -eq 0 ]
  [ "$output" = "ACEPTADO 0" ]
}

@test "acepta el tope exacto" {
  _check "100" 100
  [ "$status" -eq 0 ]
  [ "$output" = "ACEPTADO 100" ]
}

@test "sin tope usa 999999 y lo acepta exacto" {
  run bash -c 'source "$1"; require_uint N 999999 && echo ok' _ "$LIB"
  [ "$status" -eq 0 ]
  [ "$output" = "ok" ]
}

@test "el código de salida se fija con el cuarto argumento" {
  _check "x" 100 1
  [ "$status" -eq 1 ]
  [ ! -e "$MARK" ]
}

@test "el código de salida y el tope no se heredan del entorno" {
  run env UINT_FAIL_RC=0 UINT_MAX=9999999 bash -c 'source "$1"; require_uint N 1000000; echo SIGUE' _ "$LIB"
  [ "$status" -eq 2 ]
  [[ "$output" != *SIGUE* ]]
}

@test "un tope malformado no se evalúa: falla cerrado sin ejecutar" {
  _check "1" "$PAYLOAD"
  [ "$status" -eq 2 ]
  [[ "$output" != *ACEPTADO* ]]
  [ ! -e "$MARK" ]
}

@test "_require_uint conserva la firma de los consumidores" {
  run bash -c 'source "$1"; UINT_FAIL_RC=1; _require_uint N "$2"' _ "$LIB" "$PAYLOAD"
  [ "$status" -eq 1 ]
  [ ! -e "$MARK" ]
}

# --- Consumidores ---

@test "court-review.sh carga la biblioteca desde su directorio, no desde el cwd" {
  cd "$TMPDIR"
  run bash "$ROOT_REAL/scripts/court-review.sh" score "$PAYLOAD" 0 0 0
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR: C must be an integer 0-999999 without leading zeros"* ]]
  [ ! -e "$MARK" ]
}

@test "coherence-court.sh carga la biblioteca desde su directorio y sale con 1" {
  cd "$TMPDIR"
  run bash "$ROOT_REAL/scripts/coherence-court.sh" score "$PAYLOAD" 0 0 0
  [ "$status" -eq 1 ]
  [[ "$output" == *"ERROR: C must be an integer 0-999999 without leading zeros"* ]]
  [ ! -e "$MARK" ]
}

@test "sin la biblioteca los consumidores fallan cerrado" {
  mkdir -p "$TMPDIR/sinlib"
  cp "$ROOT_REAL/scripts/court-review.sh" "$ROOT_REAL/scripts/coherence-court.sh" "$TMPDIR/sinlib/"
  cd "$TMPDIR"
  run bash "$TMPDIR/sinlib/court-review.sh" score "$PAYLOAD" 0 0 0
  [ "$status" -ne 0 ]
  [[ "$output" == *"uint.sh"* ]]
  run bash "$TMPDIR/sinlib/coherence-court.sh" score "$PAYLOAD" 0 0 0
  [ "$status" -ne 0 ]
  [[ "$output" == *"uint.sh"* ]]
  [ ! -e "$MARK" ]
}

# --- Repo: una sola definición ---

@test "ningún fichero fuera de scripts/lib/uint.sh define _require_uint ni require_uint" {
  local fn='_?require_uint'
  local def="^[[:space:]]*(function[[:space:]]+)?${fn}[[:space:]]*(\\(\\))?[[:space:]]*\\{"
  local def2="^[[:space:]]*(function[[:space:]]+)?${fn}[[:space:]]*\\(\\)"
  run git -C "$ROOT_REAL" grep --untracked -nE -e "$def" -e "$def2" -- ':!scripts/lib/uint.sh'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run git -C "$ROOT_REAL" grep --untracked -nE -e "$def2" -- scripts/lib/uint.sh
  [ "$status" -eq 0 ]
}
