#!/usr/bin/env bats
# SE-565 (y hermanas SE-563/564): las specs públicas no revelan ni ubican copias de diseño privadas.

setup() { cd "$(dirname "$BATS_TEST_FILENAME")/.." || exit 1; }

# Estado 0 si hay referencia privada (e imprime la línea), 1 si no; 2 si falta un fichero.
private_refs() {
  grep -n -i -E \
    -e 'material de diseño|diseño previo' \
    -e '(~|\$HOME|\$\{HOME\})/' \
    -e '/(home|Users)/[[:alnum:]_.-]+|[A-Z]:\\Users\\' \
    -e '\.(savia|savia-memory|yema)/|personal-vault|external-memory' \
    "$@"
}

# Artefactos públicos de las tres specs bajo la raíz $1. Los fragmentos son
# opcionales: scripts/changelog-consolidate.sh los borra. El resto es obligatorio.
scan_artifacts() {
  local frag
  local -a files=("$1"/docs/propuestas/SE-56[345]-*.md "$1"/docs/propuestas/LOG.d/SE-56[345]-*.md
    "$1"/docs/propuestas/planning.d/SE-56[345].json)
  for frag in "$1"/CHANGELOG.d/*se565*.md; do
    if [ -e "$frag" ]; then files+=("$frag"); fi
  done
  private_refs "${files[@]}"
}

@test "specs SE-563/564/565 sin referencia a copia de diseño privada" {
  run grep -n -i -E "copia (de diseño )?privada" docs/propuestas/SE-563-*.md docs/propuestas/SE-564-*.md docs/propuestas/SE-565-*.md
  [ "$status" -eq 1 ]
}

@test "specs SE-563/564/565 sin ubicar Labs como lugar de reconciliación" {
  run grep -n -i -E "(en|nace en|reconcilia.*en) Labs" docs/propuestas/SE-563-*.md docs/propuestas/SE-564-*.md docs/propuestas/SE-565-*.md
  [ "$status" -eq 1 ]
}

@test "specs SE-563/564/565 sin detalle de debilidades de aprobación abiertas" {
  run grep -n -i -E '[[:alnum:]_-]+\.sock|vías de autoaprobación|S0 de SE-446 registró' \
    docs/propuestas/SE-563-*.md docs/propuestas/SE-564-*.md docs/propuestas/SE-565-*.md
  [ "$status" -eq 1 ]
}

@test "SE-565 conserva el veto a operaciones de agente mientras SE-446 siga abierto" {
  run grep -c -E 'SE-446 no está cerrada con evidencia pública|\*\*AC-7\.\*\*' docs/propuestas/SE-565-*.md
  [ "$output" -eq 2 ]
}

@test "SE-565 sigue PROPOSED" {
  run grep -c -i "PROPOSED" docs/propuestas/SE-565-*.md
  [ "$output" -ge 1 ]
}

@test "los niveles de clasificación son texto legítimo" {
  printf '%s\n' "Un documento de nivel N1 puede proyectarse." "Nunca se rebaja a N1." > "$BATS_TEST_TMPDIR/ok.md"
  run private_refs "$BATS_TEST_TMPDIR/ok.md"
  [ "$status" -eq 1 ]
}

@test "detecta referencias privadas en forma de ruta" {
  local ref
  for ref in '~/.savia/nota.md' '~/notas/diseno.md' '$HOME/.savia/x' '${HOME}/x' \
    '/home/persona/x' '/Users/persona/x' 'C:\Users\persona\x' '.savia/session-handoff.md' \
    '.savia-memory/auto/MEMORY.md' '.yema/estado' 'personal-vault/profile' '.claude/external-memory/auto'; do
    printf 'Ver %s para el detalle.\n' "$ref" > "$BATS_TEST_TMPDIR/bad.md"
    run private_refs "$BATS_TEST_TMPDIR/bad.md"
    [ "$status" -eq 0 ] || { echo "no detectada: $ref"; return 1; }
  done
}

@test "detecta la atribución a material de diseño previo" {
  echo "Si algún material de diseño previo dice otra cosa." > "$BATS_TEST_TMPDIR/bad.md"
  run private_refs "$BATS_TEST_TMPDIR/bad.md"
  [ "$status" -eq 0 ]
}

@test "los fragmentos de SE-563/564/565 no disparan la puerta de deriva de specs" {
  run bash scripts/spec-status-drift-audit.sh --json
  [[ "$output" == *'"verdict":'* ]]
  run grep -E '"id":"SE-56[345]"' <<<"$output"
  [ "$status" -eq 1 ]
}

@test "artefactos de SE-563/564/565 sin referencias privadas" {
  run scan_artifacts .
  [ "$status" -eq 1 ]
}

# Copia de los artefactos sin fragmentos, como queda tras changelog-consolidate.
consolidated_tree() {
  local root="$BATS_TEST_TMPDIR/tree"
  mkdir -p "$root/docs/propuestas/LOG.d" "$root/docs/propuestas/planning.d" "$root/CHANGELOG.d"
  cp docs/propuestas/SE-56[345]-*.md "$root/docs/propuestas/"
  cp docs/propuestas/LOG.d/SE-56[345]-*.md "$root/docs/propuestas/LOG.d/"
  cp docs/propuestas/planning.d/SE-56[345].json "$root/docs/propuestas/planning.d/"
  echo "$root"
}

@test "la comprobación sigue en verde tras consolidar el CHANGELOG" {
  run scan_artifacts "$(consolidated_tree)"
  [ "$status" -eq 1 ]
}

@test "la comprobación cubre todos los fragmentos de SE-565" {
  local root
  root="$(consolidated_tree)"
  echo "Ver ~/notas/diseno.md." > "$root/CHANGELOG.d/20261221-se565-private-refs-test.md"
  run scan_artifacts "$root"
  [ "$status" -eq 0 ]
}

@test "sin las specs la comprobación da error, no verde" {
  run scan_artifacts "$BATS_TEST_TMPDIR/vacio"
  [ "$status" -eq 2 ]
}
