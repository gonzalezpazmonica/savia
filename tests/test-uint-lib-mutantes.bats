#!/usr/bin/env bats
# Ref: scripts/lib/uint.sh, scripts/court-review.sh, scripts/coherence-court.sh
# Auditoría de mutación de #1724 (docs/evidence/mutacion/pr1724-uint-lib.md).
# Cada test mata al menos un mutante que tests/test-uint-lib.bats dejaba vivo
# (L15): si sobrevive, un valor externo vuelve a llegar a $(( )) o la puerta
# sale con 0 en un rechazo. Los rechazos se comprueban con centinela.

setup() {
  export TMPDIR="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  ROOT_REAL="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LIB="$ROOT_REAL/scripts/lib/uint.sh"
  MARK="$TMPDIR/pwned"
  PAYLOAD="HOME[\$(touch $MARK)]"
  cd "$TMPDIR"
}

# _check VALUE MAX [RC] — require_uint en un bash limpio; SIGUE solo si acepta.
_check() {
  run bash -c 'source "$1" || exit 99; require_uint N "$2" "$3" ${4:+"$4"}; echo "SIGUE $2"' \
    _ "$LIB" "$@"
}

# Valores de ataque del encargo; "c" es el centinela relativo de a[$(touch c)].
_attack_values() {
  printf '%s\0' '1+1' 'a[$(touch c)]' '08' '-1' ' 1' $'1\n2' '' \
    '99999999999999999999' "$PAYLOAD"
}

@test "M05: 08 (octal inválido) se rechaza con el mensaje de formato" {
  _check "08" 100
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR: N must be an integer 0-100 without leading zeros: '08'"* ]]
  [[ "$output" != *SIGUE* ]]
}

@test "ataque: ningún valor de la lista pasa require_uint ni ejecuta nada" {
  local v
  while IFS= read -r -d '' v; do
    _check "$v" 100
    [ "$status" -eq 2 ] || { echo "aceptado o rc=$status: [$v]"; return 1; }
    [[ "$output" != *SIGUE* ]]
    [[ "$output" == *"without leading zeros"* ]]
  done < <(_attack_values)
  [ ! -e "$MARK" ]
  [ ! -e "$TMPDIR/c" ]
}

@test "ataque: court-review.sh score rechaza cada valor en cada posición con 2" {
  local v pos args
  while IFS= read -r -d '' v; do
    for pos in 0 1 2 3; do
      args=(0 0 0 0); args[$pos]="$v"
      run bash "$ROOT_REAL/scripts/court-review.sh" score "${args[@]}"
      [ "$status" -eq 2 ] || { echo "pos=$pos rc=$status: [$v]"; return 1; }
      [[ "$output" != *"score="* ]]
    done
  done < <(_attack_values)
  [ ! -e "$MARK" ]
  [ ! -e "$TMPDIR/c" ]
}

@test "ataque: coherence-court.sh score y gate rechazan cada valor con 1" {
  local v pos args
  while IFS= read -r -d '' v; do
    [ -z "$v" ] && continue   # el vacío se cubre aparte: score exige cuatro argumentos (${1-}) y falla sin ellos
    for pos in 0 1 2 3; do
      args=(0 0 0 0); args[$pos]="$v"
      run bash "$ROOT_REAL/scripts/coherence-court.sh" score "${args[@]}"
      [ "$status" -eq 1 ] || { echo "score pos=$pos rc=$status: [$v]"; return 1; }
      [[ "$output" != *"score="* ]]
    done
    run bash "$ROOT_REAL/scripts/coherence-court.sh" gate "$v"
    [ "$status" -eq 1 ] || { echo "gate rc=$status: [$v]"; return 1; }
    [[ "$output" == *"ERROR:"* ]]
    run bash "$ROOT_REAL/scripts/coherence-court.sh" gate 50 --threshold "$v"
    [ "$status" -eq 1 ] || { echo "threshold rc=$status: [$v]"; return 1; }
    [[ "$output" == *"ERROR:"* ]]
  done < <(_attack_values)
  [ ! -e "$MARK" ]
  [ ! -e "$TMPDIR/c" ]
}

@test "M12: un tope de 20 cifras es un tope inválido, no un número que desborda" {
  _check "1" "99999999999999999999"
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR: N has an invalid maximum: '99999999999999999999'"* ]]
  [[ "$output" != *SIGUE* ]]
}

@test "M13/M14: un RC 0 en el cuarto argumento no convierte el rechazo en éxito" {
  _check "x" 100 0
  [ "$status" -eq 2 ]
  [[ "$output" != *SIGUE* ]]
}

@test "M13/M15: un RC 256 (exit 256 = 0) tampoco" {
  _check "x" 100 256
  [ "$status" -eq 2 ]
  [[ "$output" != *SIGUE* ]]
}

@test "M21: UINT_FAIL_RC del entorno no cambia el código de salida" {
  run env UINT_FAIL_RC=7 bash -c 'source "$1"; require_uint N x 100; echo SIGUE' _ "$LIB"
  [ "$status" -eq 2 ]
  [[ "$output" != *SIGUE* ]]
}

@test "M22: UINT_MAX del entorno no cambia el tope por defecto" {
  run env UINT_MAX=5 bash -c 'source "$1"; require_uint N 10; echo SIGUE' _ "$LIB"
  [ "$status" -eq 0 ]
  [ "$output" = "SIGUE" ]
}

@test "M23: _UINT_RE del entorno no relaja la regex" {
  run env _UINT_RE='.*' bash -c 'source "$1"; require_uint N "$2" 100; echo SIGUE' _ "$LIB" "$PAYLOAD"
  [ "$status" -eq 2 ]
  [[ "$output" != *SIGUE* ]]
  [ ! -e "$MARK" ]
}

@test "M25: el tope por defecto es 999999, también en el mensaje" {
  run bash -c 'source "$1"; require_uint N x' _ "$LIB"
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR: N must be an integer 0-999999 without leading zeros: 'x'"* ]]
  run bash -c 'source "$1"; require_uint N 1000000' _ "$LIB"
  [ "$status" -eq 2 ]
}

@test "M28: _require_uint respeta el tercer argumento como tope" {
  run bash -c 'source "$1"; _require_uint N 101 100; echo SIGUE' _ "$LIB"
  [ "$status" -eq 2 ]
  [[ "$output" == *"out of range 0-100: '101'"* ]]
  run bash -c 'source "$1"; _require_uint N 100 100; echo SIGUE' _ "$LIB"
  [ "$status" -eq 0 ]
  [ "$output" = "SIGUE" ]
}

@test "M27: un rechazo de _require_uint corta al llamante, no solo a un subshell" {
  run bash -c 'source "$1"; UINT_FAIL_RC=1; _require_uint N "$2"; echo SIGUE' _ "$LIB" "$PAYLOAD"
  [ "$status" -eq 1 ]
  [[ "$output" != *SIGUE* ]]
  [ ! -e "$MARK" ]
}

@test "M16-M20: cada rama de rechazo corta al llamante con el RC pedido" {
  local v m
  for v in "x:100" "101:100" "1:x"; do
    m="${v#*:}"; v="${v%%:*}"
    run bash -c 'source "$1"; require_uint N "$2" "$3" 5; echo SIGUE' _ "$LIB" "$v" "$m"
    [ "$status" -eq 5 ] || { echo "rama $v/$m rc=$status"; return 1; }
    [[ "$output" != *SIGUE* ]]
  done
}

@test "C04/R06: sin biblioteca cada consumidor sale con su código, sin ejecutar" {
  mkdir -p "$TMPDIR/sinlib"
  cp "$ROOT_REAL/scripts/court-review.sh" "$ROOT_REAL/scripts/coherence-court.sh" "$TMPDIR/sinlib/"
  run bash "$TMPDIR/sinlib/court-review.sh" score "$PAYLOAD" 0 0 0
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR: cannot load"*"uint.sh"* ]]
  run bash "$TMPDIR/sinlib/coherence-court.sh" score "$PAYLOAD" 0 0 0
  [ "$status" -eq 1 ]
  [[ "$output" == *"ERROR: cannot load"*"uint.sh"* ]]
  [ ! -e "$MARK" ]
}
