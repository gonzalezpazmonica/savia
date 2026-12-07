#!/usr/bin/env bats
# tests/test-path-contain-lint-corte.bats — fusion11 P2-2 (Codex, PR 1771).
# `return` fuera de una función y `continue`/`break` fuera de un bucle no detienen el
# script: el rm siguiente se ejecuta (el primer test lo demuestra). Rediseño: el lint ya no
# razona sobre el corte; todo `rm -rf "$v"` directo es hallazgo y el mismo borrado con
# safe_rm_rf (contención al ejecutarse) queda limpio. Estos casos siguen como regresión.

REPO="${BATS_TEST_DIRNAME}/.."
LINT="${REPO}/scripts/path-contain-lint.sh"

setup() {
  W="$(mktemp -d)"
  mkdir -p "${W}/repo/scripts"
  : > "${W}/repo/scripts/path-contain.baseline"
}

teardown() {
  [[ -n "${W:-}" && -d "$W" ]] && rm -rf "$W"
}

_lint_falla() {
  printf '#!/bin/bash\n%b\nrm -rf "$v"\n' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"*"v"* ]]
  printf '#!/bin/bash\n%b\nsafe_rm_rf "$ROOT" "$v"\n' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

# _falla_fichero CONTENIDO: con `rm -rf ` directo, hallazgo; con `safe_rm_rf "$ROOT" `, limpio.
_falla_fichero() {
  local safe="${1//rm -rf /safe_rm_rf \"\$ROOT\" }"
  printf '%b' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"* ]]
  printf '%b' "$safe" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

@test "f11 P2-2: el flujo declarado protegido se ejecuta de verdad y el rm borra (|| return en el nivel superior)" {
  mkdir -p "${W}/victima"
  : > "${W}/victima/dato"
  printf '#!/bin/bash\nrequire_contained() { return 1; }\nv="%s/victima"\nrequire_contained "$ROOT" "$v" || return 1\nrm -rf "$v"\n' "$W" > "${W}/s.sh"
  run bash "${W}/s.sh"
  # prueba el peligro: el return no detuvo el script
  [[ ! -e "${W}/victima" ]]
}

@test "f11 P2-2: || return en el nivel superior no cuenta" {
  _lint_falla 'require_contained "$ROOT" "$v" || return 1'
}

@test "f11 P2-2: || { return; } en el nivel superior no cuenta" {
  _lint_falla 'require_contained "$ROOT" "$v" || { echo mal; return 1; }'
}

@test "f11 P2-2: if ! then return en el nivel superior no cuenta" {
  _lint_falla 'if ! require_contained "$ROOT" "$v"; then\n  return 1\nfi'
}

@test "f11 P2-2: || return dentro de una función sí cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla_fichero '#!/bin/bash\nborra() {\n  local v="$1"\n  require_contained "$ROOT" "$v" || return 1\n  rm -rf "$v"\n}\n'
}

@test "f11 P2-2: función de una línea con || return cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla_fichero '#!/bin/bash\nborra() { require_contained "$ROOT" "$1" || return 1; rm -rf "$1"; }\n'
}

@test "f11 P2-2: función con la llave en la línea siguiente y return cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla_fichero '#!/bin/bash\nborra()\n{\n  require_contained "$ROOT" "$1" || return 1\n  rm -rf "$1"\n}\n'
}

@test "f11 P2-2: return tras cerrar la función ya es nivel superior y no cuenta" {
  _lint_falla 'f() {\n  echo hola\n}\nrequire_contained "$ROOT" "$v" || return 1'
}

@test "f11 P2-2: if ! then continue fuera de un bucle no cuenta" {
  _lint_falla 'if ! require_contained "$ROOT" "$v"; then\n  continue\nfi'
}

@test "f11 P2-2: if ! then continue dentro de un bucle sí cuenta (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla_fichero '#!/bin/bash\nfor v in a b; do\n  if ! require_contained "$ROOT" "$v"; then\n    continue\n  fi\n  rm -rf "$v"\ndone\n'
}

@test "f11 P2-2: continue tras cerrar el bucle no cuenta" {
  _lint_falla 'for x in a; do\n  echo "$x"\ndone\nif ! require_contained "$ROOT" "$v"; then\n  continue\nfi'
}

# r1 P2-1: el corte con return/continue/break vale solo hasta que se cierra su función o bucle.
@test "r1 P2-1: || return dentro de una función no protege un rm del nivel superior (c1)" {
  _lint_falla 'chk() {\n  require_contained "$ROOT" "$v" || return 1\n}\nchk'
}

@test "r1 P2-1: la comprobación en una función no protege el rm de otra función (c3)" {
  printf '#!/bin/bash\na() {\n  require_contained "$ROOT" "$v" || return 1\n}\nb() {\n  rm -rf "$v"\n}\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"*"v"* ]]
}

@test "r1 P2-1: || continue dentro de un bucle no protege un rm tras el bucle" {
  _lint_falla 'for v in a b; do\n  require_contained "$ROOT" "$v" || continue\ndone'
}

@test "r1 P2-1: || break dentro de un bucle no protege un rm tras el bucle" {
  _lint_falla 'for v in a b; do\n  require_contained "$ROOT" "$v" || break\ndone'
}

@test "r1 P2-1: el rm en la misma función que el return sigue contando (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla_fichero '#!/bin/bash\nb() {\n  require_contained "$ROOT" "$v" || return 1\n  echo x\n  rm -rf "$v"\n}\n'
}

@test "r1 P2-1: una función anidada o posterior no hereda el return de otra" {
  printf '#!/bin/bash\na() { require_contained "$ROOT" "$v" || return 1; }\nb() { rm -rf "$v"; }\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
}

# r1 P2-2: exit dentro de una función con cuerpo en subshell solo sale del subshell.
@test "r1 P2-2: || exit en una función con cuerpo ( ) no protege el rm posterior (c6)" {
  _lint_falla 'f() (\n  require_contained "$ROOT" "$v" || exit 1\n)\nf'
}

@test "r1 P2-2: || exit y rm dentro del mismo subshell de función sí cuentan (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla_fichero '#!/bin/bash\nf() (\n  require_contained "$ROOT" "$v" || exit 1\n  rm -rf "$v"\n)\n'
}

@test "r1 P2-2: || exit en el nivel superior sigue protegiendo (rediseño: con rm directo es hallazgo; con safe_rm_rf, limpio)" {
  _falla_fichero '#!/bin/bash\nrequire_contained "$ROOT" "$v" || exit 1\nrm -rf "$v"\n'
}
