#!/usr/bin/env bats

setup() {
  root="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  fixture="$(mktemp -d)"
  mkdir -p "$fixture/repo/scripts" "$fixture/repo/CHANGELOG.d" "$fixture/outside"
  cp "$root/scripts/criterio-init.sh" "$fixture/repo/scripts/"
}

teardown() {
  rm -rf "$fixture"
}

@test "bootstrap escribe en su repositorio desde otro directorio y no usa DRAFTS_DIR externo" {
  cd "$fixture/outside"
  export DRAFTS_DIR="$fixture/outside/intruso"
  run bash "$fixture/repo/scripts/criterio-init.sh"
  [ "$status" -eq 0 ]
  [ -s "$fixture/repo/data/relacion/criterio-drafts/CRIT-PROPUESTAS.md" ]
  [ ! -e "$DRAFTS_DIR/CRIT-PROPUESTAS.md" ]
}

@test "bootstrap falla si el destino de borradores no es un directorio" {
  mkdir -p "$fixture/repo/data/relacion"
  touch "$fixture/repo/data/relacion/criterio-drafts"
  cd "$fixture/outside"
  run bash "$fixture/repo/scripts/criterio-init.sh"
  [ "$status" -ne 0 ]
}
