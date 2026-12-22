#!/usr/bin/env bats
# Revisión r1 del tren integra-20261222 (P2-1 y P2-2): lo que publican los textos
# tiene que ser cierto y no llevar datos del equipo de trabajo de nadie.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  FRAG="$ROOT/CHANGELOG.d/c8-lint-aritmetica.md"
}

@test "el fragmento del lint no promete rc=0 si el lint no sale con rc=0" {
  # Consolidado el fragmento en CHANGELOG.md, no queda nada que comprobar aquí.
  [ -f "$FRAG" ] || return 0
  run bash "$ROOT/scripts/lint-aritmetica-sin-uint.sh"
  if [ "$status" -ne 0 ]; then
    run grep -E 'sale con rc=0' "$FRAG"
    [ "$status" -eq 1 ]
  fi
}

@test "el fragmento del lint cuenta las 15 entradas retiradas, incluidas las de #1836" {
  [ -f "$FRAG" ] || return 0
  grep -q 'Retira 15 entradas' "$FRAG"
  grep -q '#1836' "$FRAG"
}

@test "la evidencia de SE-537 usa la fórmula neutra sobre la cuenta" {
  local doc="$ROOT/docs/evidence/se537/s0-medicion-stream-json.md"
  run grep -iE 'Mac del trabajo|condiciones de la organización' "$doc"
  [ "$status" -eq 1 ]
  grep -q 'En algunos equipos solo vale la cuenta de Claude que fija la organización' "$doc"
}
