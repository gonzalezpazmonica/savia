#!/usr/bin/env bats
# tests/test-path-contain-lint-corte.bats — fusion11 P2-2 (Codex, PR 1771).
# El lint de contención solo debe dar por contenida una variable si el fallo de
# require_contained detiene de verdad el script. `return` fuera de una función y
# `continue`/`break` fuera de un bucle no lo detienen: el rm siguiente se ejecuta.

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
}

_lint_pasa_fichero() {
  printf '%b' "$1" > "${W}/repo/scripts/a.sh"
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

@test "f11 P2-2: || return dentro de una función sí cuenta" {
  _lint_pasa_fichero '#!/bin/bash\nborra() {\n  local v="$1"\n  require_contained "$ROOT" "$v" || return 1\n  rm -rf "$v"\n}\n'
}

@test "f11 P2-2: función de una línea con || return cuenta" {
  _lint_pasa_fichero '#!/bin/bash\nborra() { require_contained "$ROOT" "$1" || return 1; rm -rf "$1"; }\n'
}

@test "f11 P2-2: función con la llave en la línea siguiente y return cuenta" {
  _lint_pasa_fichero '#!/bin/bash\nborra()\n{\n  require_contained "$ROOT" "$1" || return 1\n  rm -rf "$1"\n}\n'
}

@test "f11 P2-2: return tras cerrar la función ya es nivel superior y no cuenta" {
  _lint_falla 'f() {\n  echo hola\n}\nrequire_contained "$ROOT" "$v" || return 1'
}

@test "f11 P2-2: if ! then continue fuera de un bucle no cuenta" {
  _lint_falla 'if ! require_contained "$ROOT" "$v"; then\n  continue\nfi'
}

@test "f11 P2-2: if ! then continue dentro de un bucle sí cuenta" {
  _lint_pasa_fichero '#!/bin/bash\nfor v in a b; do\n  if ! require_contained "$ROOT" "$v"; then\n    continue\n  fi\n  rm -rf "$v"\ndone\n'
}

@test "f11 P2-2: continue tras cerrar el bucle no cuenta" {
  _lint_falla 'for x in a; do\n  echo "$x"\ndone\nif ! require_contained "$ROOT" "$v"; then\n  continue\nfi'
}
