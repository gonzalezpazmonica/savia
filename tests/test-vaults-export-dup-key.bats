#!/usr/bin/env bats
# Revisión del tren A (#1836), hallazgo 1: la exportación de cúpulas decidía el nivel
# con la primera línea `confidentiality:`. Clave duplicada o no interpretable = nivel
# desconocido y no sale.
# Ref: docs/specs/SE-481-vaults-classification-fail-closed.spec.md

REPO="${BATS_TEST_DIRNAME}/.."

setup() {
  set -uo pipefail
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

# Revisión r1 (P2-1): los casos que el motor (note-level.ts) pone en cuarentena.

@test "clave duplicada camuflada con BOM literal no sale" {
  note '---\nconfidentiality: N1\n\xef\xbb\xbfconfidentiality: N3\n---\nsecreto\n'
  export_note
  assert_filtered
}

@test "clave duplicada camuflada con BOM escapado no sale" {
  note '---\nconfidentiality: N1\n"\\uFEFFconfidentiality": N3\n---\nsecreto\n'
  export_note
  assert_filtered
}

@test "nivel en bloque literal (acaba en salto de línea) no sale" {
  note '---\nconfidentiality: |\n  N1\n---\nsecreto\n'
  export_note
  assert_filtered
}

@test "nivel con un carácter prohibido por el motor no sale" {
  local v
  for v in 'N1\\n' '\\tN1' 'N1\\x85' 'N1\\u200B' 'N1\\uFEFF' '\\u00ADN1'; do
    note "---\nconfidentiality: \"$v\"\n---\nsecreto\n"
    export_note
    assert_filtered || { echo "exporta: $v"; false; }
  done
}

@test "clave camuflada con un control que el motor no recorta no sale" {
  note '---\n"confidentiality\\x85": N1\n---\nsecreto\n'
  export_note
  assert_filtered
}

# Revisión r1 (P2-3): sin PyYAML se aborta diciendo la causa real.

@test "vaults-export sin PyYAML aborta y nombra PyYAML, no un enlace simbólico" {
  mkdir -p "$T/r/scripts" "$T/r/config" "$T/r/v" "$T/bin"
  cp "$REPO/scripts/vaults-export.sh" "$REPO/scripts/vaults-export-copy.py" "$T/r/scripts/"
  printf 'vaults:\n  v1:\n    path: v\n    max_confidentiality: N2\n' > "$T/r/config/vaults.yaml"
  printf -- '---\nconfidentiality: N1\n---\nok\n' > "$T/r/v/a.md"
  # python3 sin site-packages: `import yaml` falla como en un equipo sin PyYAML.
  printf '#!/usr/bin/env bash\nexec %q -S "$@"\n' "$(command -v python3)" > "$T/bin/python3"
  chmod +x "$T/bin/python3"
  run env PATH="$T/bin:$PATH" bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out" --max-level N2
  [ "$status" -ne 0 ]
  [ ! -e "$T/out/a.md" ]
  [[ "$output" == *"PyYAML"* ]] || { echo "$output"; false; }
  [[ "$output" != *"enlace simbólico"* ]]
}

@test "saltos de línea que solo ve PyYAML (CR suelto, NEL, U+2028, U+2029) no salen" {
  local fm
  for fm in '#\rconfidentiality: N1' '#\xe2\x80\xa8confidentiality: N1' '#\xc2\x85confidentiality: N1' \
            '#\xe2\x80\xa9confidentiality: N1' 'confidentiality: N1\n\xe2\x80\xa8' 'confidentiality:\r  N1'; do
    note "---\n$fm\n---\nsecreto\n"
    export_note
    assert_filtered || { echo "exporta: $fm"; false; }
  done
}

@test "frontmatter con CRLF dentro del bloque sigue saliendo" {
  note '---\ntitle: x\r\nconfidentiality: N1\r\n---\nok\n'
  export_note
  [ "$status" -eq 0 ]
}

@test "nivel null o empty no sale" {
  local v
  for v in '' ' null' ' ~' ' ""' ' "   "'; do
    note "---\nconfidentiality:$v\n---\nsecreto\n"
    export_note
    assert_filtered || { echo "exporta: [$v]"; false; }
  done
}

@test "frontmatter large, por encima del tope de 64 KiB, no sale" {
  { printf -- '---\nconfidentiality: N1\ntitle: '; head -c 70000 /dev/zero | tr '\0' 'x'; printf '\n---\nsecreto\n'; } > "$T/v/a.md"
  export_note
  assert_filtered
}

@test "nota empty o sin frontmatter no sale" {
  : > "$T/v/a.md"
  export_note
  assert_filtered
  note 'solo texto\n'
  export_note
  assert_filtered
}
