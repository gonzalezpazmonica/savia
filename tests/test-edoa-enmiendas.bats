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
