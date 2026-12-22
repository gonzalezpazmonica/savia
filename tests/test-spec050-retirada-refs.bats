#!/usr/bin/env bats
# SPEC-050 retirada: ninguna spec vigente la presenta como pieza en uso.

setup() { cd "$(dirname "$BATS_TEST_FILENAME")/.." || exit 1; }

@test "SE-527 no manda tocar un fichero que ya no existe" {
  [ ! -e scripts/reaction-engine-core.py ]
  run grep -n 'reaction-engine' docs/specs/SE-527-recorte-de-agentes-sobrantes.spec.md
  [ "$status" -eq 1 ]
}

@test "SPEC-051 solo nombra SPEC-050 diciendo que está retirada" {
  local spec=docs/propuestas/SPEC-051-session-state-machine.md
  run grep -c -i -E 'SPEC-050|reaction engine' "$spec"
  [ "$output" -eq 0 ]
  run bash -c "grep -n -i -E 'SPEC-050|reaction engine' $spec | grep -v -i 'retirad'"
  [ "$status" -eq 1 ]
}

@test "SPEC-051 no conserva contadores del motor de reacciones retirado" {
  local spec=docs/propuestas/SPEC-051-session-state-machine.md
  [ -s "$spec" ]
  run grep -n -i 'reaction_retries' "$spec"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}
