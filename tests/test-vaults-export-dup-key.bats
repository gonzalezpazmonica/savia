#!/usr/bin/env bats
# Revisión del tren A (#1836), hallazgo 1: la exportación de cúpulas decidía el nivel
# con la primera línea `confidentiality:`. Clave duplicada o no interpretable = nivel
# desconocido y no sale.

REPO="${BATS_TEST_DIRNAME}/.."

setup() {
  T="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  mkdir -p "$T/v"
}

note() { printf -- "$1" > "$T/v/a.md"; }
export_note() { run python3 -I "$REPO/scripts/vaults-export-copy.py" "$T/v" a.md "$T/o/a.md" 2; }
assert_filtered() { [ "$status" -eq 3 ]; [ ! -e "$T/o/a.md" ]; }

@test "clave duplicada N1 y después N3 no sale con --max-level N2" {
  note '---\nconfidentiality: N1\nconfidentiality: N3\n---\nsecreto\n'
  export_note
  assert_filtered
}

@test "clave duplicada con la segunda entre comillas no sale" {
  note '---\nconfidentiality: N1\n"confidentiality": N3\n---\nsecreto\n'
  export_note
  assert_filtered
}

@test "clave duplicada con distinta capitalización no sale" {
  note '---\nconfidentiality: N1\nConfidentiality: N3\n---\nsecreto\n'
  export_note
  assert_filtered
}

@test "frontmatter que no es YAML válido no sale" {
  note '---\nconfidentiality: N1\ntitle: [roto\n---\nsecreto\n'
  export_note
  assert_filtered
}

@test "frontmatter sin cierre no sale" {
  note '---\nconfidentiality: N1\nsecreto\n'
  export_note
  assert_filtered
}

@test "nivel que solo llega por merge key no sale" {
  note '---\nbase: &b {confidentiality: N1}\n<<: *b\n---\nsecreto\n'
  export_note
  assert_filtered
}

@test "nivel no textual no sale" {
  note '---\nconfidentiality: [N1]\n---\nsecreto\n'
  export_note
  assert_filtered
}

@test "nota válida: comillas, comentario, clave entre comillas y flujo salen" {
  local fm
  for fm in 'confidentiality: "N1"' "confidentiality: 'N2'" 'confidentiality: N2  # interno' \
            '"confidentiality": N1' '{confidentiality: N1, title: x}'; do
    note "---\n$fm\n---\nok\n"
    export_note
    [ "$status" -eq 0 ] || { echo "no exporta: $fm"; false; }
  done
}

@test "vaults-export: la nota duplicada se lista como filtrada y no se copia" {
  mkdir -p "$T/r/scripts" "$T/r/config" "$T/r/v"
  cp "$REPO/scripts/vaults-export.sh" "$REPO/scripts/vaults-export-copy.py" "$T/r/scripts/"
  printf 'vaults:\n  v1:\n    path: v\n    max_confidentiality: N2\n' > "$T/r/config/vaults.yaml"
  printf -- '---\nconfidentiality: N1\nconfidentiality: N3\n---\nsecreto\n' > "$T/r/v/dup.md"
  run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out" --max-level N2
  [ "$status" -eq 0 ]
  [ ! -e "$T/out/dup.md" ]
  [[ "$output" == *"FILTERED dup.md"* ]]
}
