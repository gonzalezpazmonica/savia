#!/usr/bin/env bats
# SE-548 (PROPOSED): decisiones de la revisión r2 (HOLD). Complementa
# test-se548-spec-contrato.bats. Cada comprobación se puede romper con
# SPEC=<copia mutada> (SE-456: un test que no puede fallar no vale).

setup() {
  REPO_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SPEC="${SPEC:-$REPO_DIR/docs/specs/SE-548-aprobar-contratos-de-yema-por-pr.spec.md}"
  [ -f "$SPEC" ]
}

linea() { grep -F -- "$1" "$SPEC" | head -1; }
seccion() { sed -n "/^### $1/,/^### $2/p" "$SPEC"; }

@test "r2 P1-1: D1 decide sobre qué forma corren errores() y la huella (vista vs resuelta)" {
  seccion D1 D2 | grep -q 'forma resuelta'
  seccion D1 D2 | grep -q 'huella_vista'
  seccion D3 D4 | grep -E '^0\. \*\*' | grep -q 'resuelta'
}

@test "r2 P1-1: el recibo guarda las dos huellas y vigente() compara con la resuelta" {
  seccion D4 D5 | grep -q '"huella_vista"'
  seccion D4 D5 | grep -q 'contrato.vigente()'
  seccion D4 D5 | grep -q 'huella resuelta'
}

@test "r2 P1-1: caso N19 forma parametrizada válida -> forma resuelta vigente" {
  l=$(linea '| N19 |')
  grep -q 'parametrizada' <<<"$l"
  grep -q 'resuelta' <<<"$l"
}

@test "r2 P1-2: la frase falsa sobre rutas privadas literales y errores() ya no está" {
  run grep -F 'conserve rutas privadas literales falla en `errores()`' "$SPEC"
  [ "$status" -ne 0 ]
}

@test "r2 P1-2: paso 0 de D3 define la comprobación de rutas privadas con prefijos" {
  l=$(seccion D3 D4 | grep -E '^0\. \*\*')
  grep -q 'rutas privadas' <<<"$l"
  grep -q 'prefijos' <<<"$l"
}

@test "r2 P1-2: caso N20 de ruta privada literal y slice S2 lo implementa" {
  linea '| N20 |' | grep -q 'ruta privada'
  linea '| S2 |' | grep -q 'prefijos'
}

@test "r2 P2-1: D7 no promete restaurar ni reactivar; usa contrato nuevo o enmienda" {
  d7=$(sed -n '/^### D7/,/^## Casos negativos/p' "$SPEC")
  run grep -qiE 'revocar y reactivar|restaurar o sustituir' <<<"$d7"
  [ "$status" -ne 0 ]
  grep -q 'contrato nuevo' <<<"$d7"
  grep -q 'enmienda' <<<"$d7"
}

@test "r2 P2-2: la comprobación de aprobación anterior pendiente está en D3 con su mecanismo" {
  l=$(seccion D3 D4 | grep -E '^10\. \*\*')
  grep -q 'pendiente' <<<"$l"
  grep -q 'primera línea' <<<"$l"
  linea '- **AC-1.' | grep -q 'once'
}

@test "r2 P2-3: la materialización arranca en en_revision y define versiones previas" {
  d4=$(seccion D4 D5)
  grep -q 'en_revision' <<<"$d4"
  grep -q 'aprobado → aprovisionado → activo' <<<"$d4"
  run grep -F 'con el estado inicial `aprobado`' <<<"$d4"
  [ "$status" -ne 0 ]
  grep -q 'historial' <<<"$d4"
}

@test "r2 P2-4: N2 separa lo mecánico y AC-11 es lista de habilitación de la operadora" {
  linea '| N2 |' | grep -q 'AC-11'
  linea '- **AC-11.' | grep -q 'lista de comprobación'
  linea '- **AC-11.' | grep -q 'operadora'
  run grep -F '## Casos negativos (todos con test' "$SPEC"
  [ "$status" -ne 0 ]
}
