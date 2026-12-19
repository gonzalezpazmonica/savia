#!/usr/bin/env bats
# Ref: docs/rules/domain/document-cycle-stop.md, revisión r1 de las enmiendas EDOA
# Comprueba que las enmiendas 2026-11-28 de SE-460 y SE-473 son coherentes con su
# propia spec y que la regla de parada tiene un consumidor que la revisora lee.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SE460="$(ls "$REPO_ROOT"/docs/specs/SE-460-*.spec.md)"
  SE473="$(ls "$REPO_ROOT"/docs/specs/SE-473-*.spec.md)"
}

# Imprime la sección «## Enmienda 2026-11-28 …» de un fichero, hasta el siguiente «## ».
amendment() {
  awk '/^## Enmienda 2026-11-28/{on=1; print; next} on && /^## /{exit} on' "$1"
}

@test "B2: la enmienda de SE-473 deja DECISION sobre el choque de AC5 con los cuatro planos" {
  run amendment "$SE473"
  [ -n "$output" ]
  grep -q 'DECISION D5' <<< "$output"
  grep 'DECISION D5' <<< "$output" | grep -q 'AC5'
}

@test "B2: AC9 de SE-473 no afirma independencia total mientras AC5 derive el plano normativo" {
  run amendment "$SE473"
  ac9="$(grep '^| AC9' <<< "$output")"
  [ -n "$ac9" ]
  [[ "$ac9" != *"Ninguna columna se calcula a partir de otra."* ]]
  [[ "$ac9" == *"D5"* ]]
}

@test "B3: SE-460 no atribuye a S3 la exclusión de entradas sustituidas" {
  run amendment "$SE460"
  [ -n "$output" ]
  ! grep -E 'S3 ya excluye.*supersedes' <<< "$output"
}

@test "B3: SE-460 no presenta S3 como ya implementado" {
  run amendment "$SE460"
  ! grep -q 'S3 filtra la entrada original' <<< "$output"
}

@test "B3: AC10 de SE-460 fija la fuente real de la caché y aísla el hueco de la derivada" {
  run amendment "$SE460"
  ac10="$(grep '^| AC10' <<< "$output")"
  [ -n "$ac10" ]
  [[ "$ac10" == *"valid_until"* ]]
  [[ "$ac10" == *"memory-cache-rebuild.sh"* ]]
  [[ "$ac10" == *"con S3"* ]]
  [[ "$ac10" != *"Falla contra main por la consulta sin filtro a la caché"* ]]
  [[ "$ac10" != *"--expires"* ]]
}

@test "N5: la regla de parada de ciclos tiene consumidor en las reglas extendidas" {
  grep -q 'document-cycle-stop.md' "$REPO_ROOT/docs/rules/domain/critical-rules-extended.md"
}

# --- Aprobación de las enmiendas por la operadora (2026-12-03) ---

SPECS_DIR() { echo "$BATS_TEST_DIRNAME/../docs/specs"; }

@test "aprobación: ninguna de las cuatro specs conserva «pendiente de aprobación» en su enmienda" {
  for p in SE-460-revalidated SE-473-contestable SE-497-code-linked SE-536-retirada; do
    f="$(ls "$(SPECS_DIR)"/$p*.spec.md)"
    run grep -E '^#+ .*(Enmienda 2026-11-28|Salvaguarda de retirada).*pendiente de aprobaci' "$f"
    [ "$status" -ne 0 ]
    grep -qE '^#+ .*(Enmienda 2026-11-28|Salvaguarda de retirada).*aprobada 2026-12-03' "$f"
  done
}

@test "aprobación: cada enmienda cita la decisión humana fechada con texto literal" {
  for p in SE-460-revalidated SE-473-contestable SE-497-code-linked SE-536-retirada; do
    f="$(ls "$(SPECS_DIR)"/$p*.spec.md)"
    grep -E 'Motivo de la versión:\*\* decisión humana' "$f" | grep -q '2026-12-03'
    grep -E 'Motivo de la versión:\*\* decisión humana' "$f" | grep -q 'Aprobar las cuatro'
  done
}

@test "aprobación: document-cycle-check no avisa de ninguna de las cuatro specs" {
  run bash "$BATS_TEST_DIRNAME/../scripts/document-cycle-check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" != *"SE-460-"* ]]
  [[ "$output" != *"SE-473-"* ]]
  [[ "$output" != *"SE-497-"* ]]
  [[ "$output" != *"SE-536-"* ]]
}

@test "aprobación: las decisiones quedan registradas con su opción y ya no son propuestas abiertas" {
  s460="$(ls "$(SPECS_DIR)"/SE-460-*.spec.md)"
  s473="$(ls "$(SPECS_DIR)"/SE-473-*.spec.md)"
  s497="$(ls "$(SPECS_DIR)"/SE-497-*.spec.md)"
  grep -q 'DECISION D4 (decidida 2026-12-03' "$s460"
  grep -q 'Fuera, a SE-486' "$s460"
  grep -q 'DECISION D5 (decidida 2026-12-03' "$s460"
  grep -q 'No, de momento' "$s460"
  grep -q 'DECISION D3 (decidida 2026-12-03' "$s473"
  grep -q 'Añadir el dato' "$s473"
  grep -q 'DECISION D5 (decidida 2026-12-03' "$s473"
  grep -q 'A: conservar autoría' "$s473"
  grep -q 'DECISION D-H09r (decidida 2026-12-03' "$s497"
  grep -q 'Sin garantía hasta S3' "$s497"
  # Negativo: ninguna decisión sigue marcada como pendiente de la operadora.
  run grep -E 'DECISION D[0-9A-Za-z-]+ \(operadora\)' "$s460" "$s473" "$s497"
  [ "$status" -ne 0 ]
}

@test "aprobación: SE-473 no reescribe S2 ahora; AC5 se reescribe al aprobar S2" {
  s473="$(ls "$(SPECS_DIR)"/SE-473-*.spec.md)"
  grep -q 'AC5 se reescribe' "$s473"
  grep -q 'al aprobar S2' "$s473"
}
