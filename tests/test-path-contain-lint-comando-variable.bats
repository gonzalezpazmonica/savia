#!/usr/bin/env bats
# Auditoría externa de Codex (2026-12-09), P2: el lint buscaba el literal `rm`, pero no una
# orden cuyo nombre sale de una variable. Reproducción: asignar `rm` a una variable y
# ejecutarla con -rf y una ruta variable daba exit 0 y salida vacía con --print-current.
# Debe marcarse.

LINT="${BATS_TEST_DIRNAME}/../scripts/path-contain-lint.sh"
FX="${BATS_TEST_DIRNAME}/fixtures/path-contain-comando-variable"

setup() {
  W="$(mktemp -d)"
  mkdir -p "$W/scripts"
  : > "$W/scripts/path-contain.baseline"
}
teardown() { [[ -n "${W:-}" && -d "$W" ]] && rm -rf "$W"; }

_marca() {
  cp "$FX/$1" "$W/scripts/x.sh"
  run bash "$LINT" --root "$W" --print-current
  [[ "$status" -eq 0 && "$output" == *"scripts/x.sh"* ]]
}
_limpio() {
  cp "$FX/$1" "$W/scripts/x.sh"
  run bash "$LINT" --root "$W" --print-current
  [[ "$status" -eq 0 && -z "$output" ]]
}

@test "informe: comando en variable con comillas se marca" { _marca informe.txt; }
@test "informe: el modo normal falla con baseline vacío" {
  cp "$FX/informe.txt" "$W/scripts/x.sh"
  run bash "$LINT" --root "$W"
  [[ "$status" -eq 1 ]]
}
@test "sin comillas" { _marca sin-comillas.txt; }
@test "con llaves" { _marca llaves.txt; }
@test "ruta absoluta en la asignación" { _marca ruta-absoluta.txt; }
@test "local y valor por defecto" { _marca local-defecto.txt; }
@test "tras sudo" { _marca sudo.txt; }
@test "dentro de un bloque, tras punto y coma" { _marca bloque.txt; }
@test "bandera larga --recursive" { _marca larga.txt; }
@test "variable que no es rm no se marca" { _limpio no-rm.txt; }
@test "rm por variable sin recursión no se marca" { _limpio sin-recursion.txt; }
@test "rm por variable con ruta literal no se marca" { _limpio literal.txt; }
@test "regresión: rm directo con variable se sigue marcando" { _marca directo.txt; }
