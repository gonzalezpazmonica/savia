#!/usr/bin/env bats

setup() {
  CASE_DIR="$(mktemp -d "$BATS_TEST_TMPDIR/case-${BATS_TEST_NUMBER}.XXXXXX")"
  ROOT="$CASE_DIR/workspace"
  HOME="$CASE_DIR/home"
  export HOME

  mkdir -p "$ROOT/scripts/lib" "$ROOT/docs/specs" "$ROOT/output" \
    "$ROOT/projects" "$ROOT/tests" "$ROOT/config" "$HOME"
  cp "$BATS_TEST_DIRNAME/../../scripts/exit-package-generate.sh" "$ROOT/scripts/"
  cp "$BATS_TEST_DIRNAME/../../scripts/exit-independence-verify.sh" "$ROOT/scripts/"
  cp "$BATS_TEST_DIRNAME/../../scripts/kg-export.sh" "$ROOT/scripts/"
  cp "$BATS_TEST_DIRNAME/../../scripts/vaults-export.sh" "$ROOT/scripts/"
  cp "$BATS_TEST_DIRNAME/../../scripts/vaults-export-copy.py" "$ROOT/scripts/"
  cp "$BATS_TEST_DIRNAME/../../scripts/lib/path-contain.sh" "$ROOT/scripts/lib/"
  cp "$BATS_TEST_DIRNAME/../../scripts/lib/safe_rmtree.py" "$ROOT/scripts/lib/"
  cp "$BATS_TEST_DIRNAME/../../scripts/lib/uint.sh" "$ROOT/scripts/lib/"
}

teardown() {
  chmod -R u+rwX -- "$CASE_DIR" 2>/dev/null || true
  rm -rf -- "$CASE_DIR"
}

make_valid_package() {
  local pkg="$1" section
  mkdir -p "$pkg"
  for section in 01-specs 02-criterion 03-decisions 04-kg 05-qa 06-kpi 07-provenance; do
    mkdir -p "$pkg/$section"
    printf 'synthetic %s\n' "$section" > "$pkg/$section/README.md"
  done
  cat > "$pkg/00-index.md" <<'INDEX'
# Synthetic exit package

## Reading guide
Read every section: 01-specs, 02-criterion, 03-decisions, 04-kg, 05-qa, 06-kpi, 07-provenance.
Format: Markdown and text.
INDEX
  (cd "$pkg" && find . -type f -print0 | xargs -0 -r sha256sum > MANIFEST.sha256)
}

@test "generate sin --include-operational omite el volcado del grafo aunque exista una BD sintética" {
  printf 'synthetic graph database\n' > "$ROOT/output/knowledge-graph.db"
  mkdir -p "$CASE_DIR/packages"

  run env HOME="$HOME" bash "$ROOT/scripts/exit-package-generate.sh" generate \
    --engagement synthetic --dest "$CASE_DIR/packages/package"

  [ "$status" -eq 0 ]
  [ ! -e "$CASE_DIR/packages/package/04-kg/kg-dump.json" ]
  [ ! -e "$CASE_DIR/packages/package/04-kg/graph.db.zst" ]
  [ ! -e "$CASE_DIR/packages/package/04-kg/graph.db.gz" ]
}

@test "generate detecta un secreto dentro de un fichero binario del paquete y lo elimina" {
  mkdir -p "$ROOT/output/test-results"
  printf 'prefix\000sk-abcdefghijklmnopqrstuvwx\377suffix' > "$ROOT/output/test-results/fixture.bin"
  mkdir -p "$CASE_DIR/packages"

  run env HOME="$HOME" bash "$ROOT/scripts/exit-package-generate.sh" generate \
    --engagement synthetic --dest "$CASE_DIR/packages/package"

  [ "$status" -ne 0 ]
  [[ "$output" == *"secret detected in export sources; package removed"* ]]
  [ ! -e "$CASE_DIR/packages/package" ]
}

@test "generate informa error y no afirma que borró el paquete si falla el borrado" {
  mkdir -p "$ROOT/output/test-results" "$CASE_DIR/bin" "$CASE_DIR/packages"
  printf 'prefix\000sk-abcdefghijklmnopqrstuvwx\377suffix' > "$ROOT/output/test-results/fixture.bin"
  cat > "$CASE_DIR/bin/python3" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
  chmod +x "$CASE_DIR/bin/python3"

  run env HOME="$HOME" PATH="$CASE_DIR/bin:$PATH" \
    bash "$ROOT/scripts/exit-package-generate.sh" generate \
      --engagement synthetic --dest "$CASE_DIR/packages/package"

  [ "$status" -ne 0 ]
  [[ "$output" == *"secret detected in export sources; package NOT removed"* ]]
  [[ "$output" != *"secret detected in export sources; package removed"* ]]
  [ -d "$CASE_DIR/packages/package" ]
}

@test "independence falla cerrado cuando no puede recorrer un directorio del paquete" {
  pkg="$CASE_DIR/package"
  make_valid_package "$pkg"
  chmod 000 "$pkg/02-criterion"

  run env HOME="$HOME" bash "$ROOT/scripts/exit-independence-verify.sh" --package "$pkg"

  [ "$status" -ne 0 ]
}

@test "independence falla cerrado ante un enlace simbólico roto en el paquete" {
  pkg="$CASE_DIR/package"
  make_valid_package "$pkg"
  ln -s "$CASE_DIR/missing-target" "$pkg/05-qa/broken.md"

  run env HOME="$HOME" bash "$ROOT/scripts/exit-independence-verify.sh" --package "$pkg"

  [ "$status" -ne 0 ]
}

@test "vaults-export no copia el destino de un enlace simbólico existente" {
  vault="$ROOT/vaults/synthetic"
  external="$CASE_DIR/external.md"
  output_dir="$CASE_DIR/export"
  mkdir -p "$vault"
  cat > "$ROOT/config/vaults.yaml" <<'CONFIG'
  synthetic:
    path: vaults/synthetic
    max_confidentiality: N2
CONFIG
  printf '%s\n' '---' 'confidentiality: N1' '---' 'synthetic external secret' > "$external"
  ln -s "$external" "$vault/linked.md"

  run env HOME="$HOME" bash "$ROOT/scripts/vaults-export.sh" \
    --vault synthetic --output "$output_dir"

  [ "$status" -eq 0 ]
  [ ! -e "$output_dir/linked.md" ]
  [[ "$output" == *"FILTERED linked.md (enlace simbólico)"* ]]
}

@test "vaults-export no copia el destino si el fichero se vuelve enlace durante la copia" {
  vault="$ROOT/vaults/synthetic"
  external="$CASE_DIR/external.md"
  output_dir="$CASE_DIR/export"
  mkdir -p "$vault" "$CASE_DIR/bin"
  cat > "$ROOT/config/vaults.yaml" <<'CONFIG'
  synthetic:
    path: vaults/synthetic
    max_confidentiality: N2
CONFIG
  printf '%s\n' '---' 'confidentiality: N1' '---' 'synthetic external secret' > "$external"
  printf '%s\n' '---' 'confidentiality: N1' '---' 'initial synthetic file' > "$vault/race.md"
  # La copia la hace vaults-export-copy.py: la carrera se inyecta justo antes de que abra race.md.
  real_py="$(command -v python3)"
  cat > "$CASE_DIR/bin/python3" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do
  if [[ "$a" == race.md && ! -L "$RACE_SRC" ]]; then
    mv -- "$RACE_SRC" "$RACE_SRC.original"
    ln -s -- "$RACE_EXTERNAL" "$RACE_SRC"
  fi
done
exec "$REAL_PY" "$@"
STUB
  chmod +x "$CASE_DIR/bin/python3"

  run env HOME="$HOME" PATH="$CASE_DIR/bin:$PATH" REAL_PY="$real_py" RACE_SRC="$vault/race.md" \
    RACE_EXTERNAL="$external" \
    bash "$ROOT/scripts/vaults-export.sh" --vault synthetic --output "$output_dir"

  [ "$status" -eq 0 ]
  [ -L "$vault/race.md" ]
  [ ! -e "$output_dir/race.md" ]
}
