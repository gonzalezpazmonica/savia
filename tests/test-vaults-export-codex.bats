#!/usr/bin/env bats

setup() {
  TEST_ROOT="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$TEST_ROOT/scripts" "$TEST_ROOT/config" "$TEST_ROOT/fixture-vault"
  cp "$BATS_TEST_DIRNAME/../scripts/vaults-export.sh" "$TEST_ROOT/scripts/"
  cp "$BATS_TEST_DIRNAME/../scripts/vaults-export-copy.py" "$TEST_ROOT/scripts/"
  cat > "$TEST_ROOT/config/vaults.yaml" <<'YAML'
vaults:
  fixture:
    path: fixture-vault
    max_confidentiality: N4b
YAML
  OUT="$BATS_TEST_TMPDIR/export"
}

write_note() {
  printf '%s' "$2" > "$TEST_ROOT/fixture-vault/$1"
}

export_fixture() {
  run bash "$TEST_ROOT/scripts/vaults-export.sh" --vault fixture --output "$OUT" --max-level N2
}

@test "filtra una nota cuyo nivel declarado supera el máximo" {
  write_note high.md $'---\nconfidentiality: N3\n---\ncontenido\n'
  export_fixture
  [ "$status" -eq 0 ]
  [ ! -e "$OUT/high.md" ]
  [[ "$output" == *"FILTERED high.md"* ]]
}

@test "pone en cuarentena clave repetida" {
  write_note duplicate.md $'---\nconfidentiality: N1\nconfidentiality: N1\n---\ncontenido\n'
  export_fixture
  [ "$status" -eq 0 ]
  [ ! -e "$OUT/duplicate.md" ]
  [[ "$output" == *"FILTERED duplicate.md"* ]]
}

@test "pone en cuarentena clave con carácter invisible" {
  write_note invisible-key.md $'---\nconfidentiality\u200b: N1\n---\ncontenido\n'
  export_fixture
  [ "$status" -eq 0 ]
  [ ! -e "$OUT/invisible-key.md" ]
}

@test "pone en cuarentena valor con carácter de control" {
  write_note control.md $'---\nconfidentiality: "N1\u0001"\n---\ncontenido\n'
  export_fixture
  [ "$status" -eq 0 ]
  [ ! -e "$OUT/control.md" ]
}

@test "pone en cuarentena bloque de texto como nivel" {
  write_note block.md $'---\nconfidentiality: |\n  N1\n---\ncontenido\n'
  export_fixture
  [ "$status" -eq 0 ]
  [ ! -e "$OUT/block.md" ]
}

@test "pone en cuarentena YAML roto" {
  write_note broken.md $'---\nconfidentiality: [N1\n---\ncontenido\n'
  export_fixture
  [ "$status" -eq 0 ]
  [ ! -e "$OUT/broken.md" ]
}

@test "pone en cuarentena bloque YAML sin cerrar" {
  write_note unclosed.md $'---\nconfidentiality: N1\ncontenido\n'
  export_fixture
  [ "$status" -eq 0 ]
  [ ! -e "$OUT/unclosed.md" ]
}

@test "exporta intacta una nota normal dentro del nivel permitido" {
  local note=$'---\ntitle: Nota simple\nconfidentiality: N2\n---\nTexto de prueba.\n'
  write_note normal.md "$note"
  export_fixture
  [ "$status" -eq 0 ]
  printf '%s' "$note" > "$BATS_TEST_TMPDIR/expected.md"
  cmp -s "$BATS_TEST_TMPDIR/expected.md" "$OUT/normal.md"
}

@test "no copia un enlace simbólico que apunta fuera de la cúpula" {
  write_note outside.md $'---\nconfidentiality: N1\n---\nexterno\n'
  ln -s "$TEST_ROOT/fixture-vault/outside.md" "$TEST_ROOT/fixture-vault/escape.md"
  export_fixture
  [ "$status" -eq 0 ]
  [ ! -e "$OUT/escape.md" ]
  [[ "$output" == *"FILTERED escape.md (enlace simbólico)"* ]]
}

@test "aborta e informa si no está disponible PyYAML" {
  mkdir -p "$BATS_TEST_TMPDIR/no-yaml-bin"
  cat > "$BATS_TEST_TMPDIR/no-yaml-bin/python3" <<'SH'
#!/usr/bin/env bash
if [[ "$1" == "-I" ]]; then
  echo "falta PyYAML" >&2
  exit 6
fi
exec /usr/bin/python3 "$@"
SH
  chmod +x "$BATS_TEST_TMPDIR/no-yaml-bin/python3"
  write_note normal.md $'---\nconfidentiality: N1\n---\ncontenido\n'
  run env PATH="$BATS_TEST_TMPDIR/no-yaml-bin:$PATH" bash "$TEST_ROOT/scripts/vaults-export.sh" --vault fixture --output "$OUT" --max-level N2
  [ "$status" -ne 0 ]
  [[ "$output" == *"falta PyYAML"* ]]
  [ ! -e "$OUT/normal.md" ]
}
