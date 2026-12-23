#!/usr/bin/env bats
# El fragmento de CHANGELOG solo recoge lo integrado en la PR.
# El fail-closed del hook context-preflight-check va en parche aparte:
# su línea de changelog viaja con el parche, no con este fragmento.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FRAG="$ROOT/CHANGELOG.d/aud2-context-receipts.md"
}

@test "el fragmento existe" {
  [ -f "$FRAG" ]
}

@test "el fragmento no promete el bloqueo del preflight de contexto" {
  run grep -i -E 'preflight de contexto|estimador' "$FRAG"
  [ "$status" -ne 0 ]
}
