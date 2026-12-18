#!/usr/bin/env bats
# test-auto-tag-fecha-pendiente.bats — auto-tag.yml solo etiqueta cabeceras con fecha ISO real
# y changelog-consolidate.yml ya no oculta el fallo de «gh pr create» (release v7).
# La puerta se ejecuta de verdad: se extrae el bloque `run:` del paso «Detect version»
# del propio workflow (no una copia), así que romper su expresión regular rompe el test.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AUTO_TAG="${AUTO_TAG_FILE:-$REPO_ROOT/.github/workflows/auto-tag.yml}"
  CONSOLIDATE="$REPO_ROOT/.github/workflows/changelog-consolidate.yml"
  TMP_AT="$(mktemp -d)"
}
teardown() { rm -rf "$TMP_AT"; }

# Extrae el script del paso «Detect version» tal cual está en el workflow.
extract_detect() {
  awk '
    /^      - name: Detect version/ { s=1; next }
    s && /^        run: \|/ { r=1; next }
    r && /^      - name:/ { exit }
    r { sub(/^          /, ""); print }
  ' "$AUTO_TAG" | sed 's/\${{ github.event.inputs.force_version }}//g'
}

# Ejecuta el bloque real sobre un CHANGELOG de prueba; deja GITHUB_OUTPUT en $TMP_AT/out.
decide() {
  local cl="$1"
  extract_detect > "$TMP_AT/detect.sh"
  [ -s "$TMP_AT/detect.sh" ]
  : > "$TMP_AT/out"
  ( cd "$TMP_AT" && cp "$cl" CHANGELOG.md && git init -q . 2>/dev/null
    GITHUB_OUTPUT="$TMP_AT/out" bash "$TMP_AT/detect.sh" >/dev/null )
}

@test "el workflow contiene la puerta de fecha ISO" {
  run grep -c "corte pendiente, no se etiqueta" "$AUTO_TAG"
  [ "$output" = "1" ]
}

@test "se extrae un bloque de decisión no vacío del workflow real" {
  run extract_detect
  [[ "$output" == *"grep -m1"* ]]
}

@test "cabecera con fecha pendiente AAAA-MM-DD no produce versión (skip=true)" {
  printf '## [Unreleased]\n\n## [7.0.0] — AAAA-MM-DD\n\n## [6.17.13] — 2026-09-14\n' > "$TMP_AT/in.md"
  decide "$TMP_AT/in.md"
  grep -qx 'skip=true' "$TMP_AT/out"
  ! grep -q '^semver=' "$TMP_AT/out"
}

@test "cabecera con fecha real produce la versión (semver=7.0.0, skip=false)" {
  printf '## [Unreleased]\n\n## [7.0.0] — 2026-12-17\n\n## [6.17.13] — 2026-09-14\n' > "$TMP_AT/in.md"
  decide "$TMP_AT/in.md"
  grep -qx 'semver=7.0.0' "$TMP_AT/out"
  grep -qx 'skip=false' "$TMP_AT/out"
}

@test "el CHANGELOG real: o la cabecera superior tiene fecha ISO o está pendiente, nunca otra cosa" {
  top=$(grep -m1 -E '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$REPO_ROOT/CHANGELOG.md")
  [[ "$top" =~ \]\ —\ ([0-9]{4}-[0-9]{2}-[0-9]{2}|AAAA-MM-DD)$ ]]
}

@test "el CHANGELOG real de la rama no etiqueta mientras la fecha esté pendiente" {
  top=$(grep -m1 -E '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$REPO_ROOT/CHANGELOG.md")
  [[ "$top" == *"AAAA-MM-DD" ]] || skip "la fecha ya está puesta: el corte se hizo"
  decide "$REPO_ROOT/CHANGELOG.md"
  grep -qx 'skip=true' "$TMP_AT/out"
}

@test "changelog-consolidate ya no traga el error de crear la PR" {
  ! grep -q -- '--label "chore" 2>/dev/null || true' "$CONSOLIDATE"
  run grep -c "Consolidación sin PR" "$CONSOLIDATE"
  [ "$output" = "1" ]
}
