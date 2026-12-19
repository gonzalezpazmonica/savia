#!/usr/bin/env bats
# Auditoría externa 2026-12-11 (informes/output): el generador de informes debe
# confinar la salida a output/, no emitir datos de ejemplo como reales y
# rechazar formatos que no sabe generar.

GEN="${BATS_TEST_DIRNAME}/../scripts/report-generator.js"

setup() {
  TMP="$(mktemp -d)"
  mkdir -p "$TMP/work"
  cd "$TMP/work"
  echo '[]' > "$TMP/items.json"
}

teardown() { rm -rf "$TMP"; }

# El rechazo debe venir de la validación, no de una dependencia ausente.
rechazado_por() {
  [ "$status" -ne 0 ]
  [[ "$output" != *"no instalado"* ]]
  [[ "$output" == *"$1"* ]]
}

@test "P1: --output con .. que sale de output/ se rechaza y no escribe" {
  run node "$GEN" --type hours --input "$TMP/items.json" \
    --output "output/reports/20261211-hours-../../../../CHANGELOG.xlsx"
  rechazado_por "fuera de output"
  [ ! -e "$TMP/work/CHANGELOG.xlsx" ]
  [ ! -e "$TMP/CHANGELOG.xlsx" ]
}

@test "P1: --output absoluto fuera de output/ se rechaza sin crear directorios" {
  run node "$GEN" --type hours --input "$TMP/items.json" --output "$TMP/fuera/x.xlsx"
  rechazado_por "fuera de output"
  [ ! -e "$TMP/fuera" ]
}

@test "P1: output/reports como enlace simbólico hacia fuera se rechaza" {
  mkdir -p output "$TMP/fuera"
  ln -s "$TMP/fuera" output/reports
  run node "$GEN" --type hours --input "$TMP/items.json" --output "output/reports/x.xlsx"
  rechazado_por "fuera de output"
  [ -z "$(ls -A "$TMP/fuera")" ]
}

@test "P1: nombre de proyecto con separadores de ruta se rechaza" {
  run node "$GEN" --type hours --input "$TMP/items.json" --project "../../x" --sprint s1
  rechazado_por "nombre"
}

@test "P1: nombre de sprint con separadores de ruta se rechaza" {
  run node "$GEN" --type hours --input "$TMP/items.json" --project ok --sprint "a/b"
  rechazado_por "nombre"
}

@test "P1: informe ejecutivo sin --datos falla cerrado (sin datos de ejemplo)" {
  run node "$GEN" --type executive --proyectos Acme --output output/e.pptx
  rechazado_por "--datos"
  [ ! -e output/e.pptx ]
}

@test "P1: --datos con JSON inválido o sin nombre se rechaza" {
  echo '{"no":"array"}' > "$TMP/d.json"
  run node "$GEN" --type executive --datos "$TMP/d.json" --output output/e.pptx
  rechazado_por "--datos"
  echo '[{"sprint":"x"}]' > "$TMP/d2.json"
  run node "$GEN" --type executive --datos "$TMP/d2.json" --output output/e.pptx
  rechazado_por "--datos"
  [ ! -e output/e.pptx ]
}

@test "P2: --format docx se rechaza explícitamente" {
  echo '[{"nombre":"Acme"}]' > "$TMP/d.json"
  run node "$GEN" --type executive --format docx --datos "$TMP/d.json" --output output/e.docx
  rechazado_por "docx"
  [ ! -e output/e.docx ]
}

@test "P1: el modo demo exige --demo explícito y no se activa solo" {
  run node "$GEN" --type executive --output output/e.pptx
  rechazado_por "--datos"
}
