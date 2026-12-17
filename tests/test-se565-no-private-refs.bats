#!/usr/bin/env bats
# SE-565 (y hermanas SE-563/564): las specs públicas no revelan ni ubican copias de diseño privadas.

setup() { cd "$(dirname "$BATS_TEST_FILENAME")/.." || exit 1; }

@test "specs SE-563/564/565 sin referencia a copia de diseño privada" {
  run grep -n -i -E "copia (de diseño )?privada" docs/propuestas/SE-563-*.md docs/propuestas/SE-564-*.md docs/propuestas/SE-565-*.md
  [ "$status" -eq 1 ]
}

@test "specs SE-563/564/565 sin ubicar Labs como lugar de reconciliación" {
  run grep -n -i -E "(en|nace en|reconcilia.*en) Labs" docs/propuestas/SE-563-*.md docs/propuestas/SE-564-*.md docs/propuestas/SE-565-*.md
  [ "$status" -eq 1 ]
}

@test "SE-565 sigue PROPOSED" {
  run grep -c -i "PROPOSED" docs/propuestas/SE-565-*.md
  [ "$output" -ge 1 ]
}

@test "SE-565 no atribuye escenarios a material de diseño previo" {
  run grep -n -i -E "material de diseño|diseño previo|nivel N1" docs/propuestas/SE-565-*.md
  [ "$status" -eq 1 ]
}
