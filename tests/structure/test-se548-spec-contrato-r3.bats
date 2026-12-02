#!/usr/bin/env bats
# SE-548 (PROPOSED): decisiones de la revisión r3 (HOLD). Complementa
# test-se548-spec-contrato.bats y ...-r2.bats. Cada comprobación se puede
# romper con SPEC=<copia mutada> (SE-456: un test que no puede fallar no vale).

setup() {
  REPO_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SPEC="${SPEC:-$REPO_DIR/docs/specs/SE-548-aprobar-contratos-de-yema-por-pr.spec.md}"
  [ -f "$SPEC" ]
}

linea() { grep -F -- "$1" "$SPEC" | head -1; }
seccion() { sed -n "/^### $1/,/^### $2/p" "$SPEC"; }

@test "r3 P1-1: D3.10b define cuándo una fusión deja de contar como pendiente" {
  l=$(seccion D3 D4 | grep -E '^10\. \*\*')
  grep -q 'aplicada' <<<"$l"
  grep -q 'descartada' <<<"$l"
  grep -q 'ventana_horas' <<<"$l"
}

@test "r3 P1-1: D4 define el recibo terminal de descarte, firmado, solo por causa permanente" {
  d4=$(seccion D4 D5)
  grep -q 'recibo de descarte' <<<"$d4"
  grep -q 'causa permanente' <<<"$d4"
  grep -q 'causa transitoria' <<<"$d4"
}

@test "r3 P1-1: el punto de arranque está fijado (merge_sha base al habilitar)" {
  seccion D2 D3 | grep -q 'merge_sha_base'
  seccion D3 D4 | grep -E '^10\. \*\*' | grep -q 'merge_sha_base'
}

@test "r3 P1-1: casos N21 (no aplicable seguida de PR nueva) y N22 (primera aplicación)" {
  linea '| N21 |' | grep -q 'PR nueva'
  linea '| N21 |' | grep -q 'se aplica'
  linea '| N22 |' | grep -q 'primera aplicación'
  linea '| N22 |' | grep -q 'merge_sha_base'
}

@test "r3 P1-1: AC-2 cubre N1-N22 y AC-8 ya no promete lo contrario" {
  linea '- **AC-2.' | grep -q 'N1–N22'
}

@test "r3 P2-1: politica.json (pública) no lleva la lista literal de prefijos privados" {
  run grep -F '"prefijos_privados": ["<directorio personal>"' "$SPEC"
  [ "$status" -ne 0 ]
  seccion D2 D3 | grep -q '{{HOME}}'
  seccion D2 D3 | grep -q 'solo marcadores'
}

@test "r3 P2-2: D1 y N19 ya no prometen invalidar el contrato al cambiar el estado privado" {
  run grep -F 'la huella resuelta cambia y el contrato deja de ser vigente' "$SPEC"
  [ "$status" -ne 0 ]
  run grep -F 'deja de ser vigente' <<<"$(linea '| N19 |')"
  [ "$status" -ne 0 ]
  seccion D1 D2 | grep -q 'no se vuelve a resolver'
}

@test "r3 P2-3: D6 define «activo» como puerta.activo() y cubre el estado tras habilitar la vía" {
  d6=$(sed -n '/^### D6/,/^### D7/p' "$SPEC")
  grep -q 'puerta.activo()' <<<"$d6"
  grep -q 'habilitar' <<<"$d6"
  grep -q 'no vigente' <<<"$d6"
}

@test "r3 P2-3: D2 avisa de que encender la vía exige reaprobar el contrato activo" {
  seccion D2 D3 | grep -q 'reaprobar'
}

@test "r3 nit: el fetch va antes del paso 0 de D3" {
  d3=$(seccion D3 D4)
  grep -qiE 'fetch.*(antes|previo)|antes.*fetch|paso previo' <<<"$d3"
  run grep -F 'tras un `git fetch` de `origin/<rama>`, `merge_commit_sha`' <<<"$d3"
  [ "$status" -ne 0 ]
}

@test "r3 nit: cuenta_aprobadora pertenece literalmente a aprobadoras (no «corresponde a una persona»)" {
  run grep -F 'debe corresponder a una persona de `aprobadoras`' "$SPEC"
  [ "$status" -ne 0 ]
  grep -q 'literalmente' <<<"$(seccion D2 D3)"
}
