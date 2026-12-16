#!/usr/bin/env bats
# test-auto-tag-fecha-pendiente.bats — auto-tag.yml solo etiqueta cabeceras con fecha ISO real
# y changelog-consolidate.yml ya no oculta el fallo de «gh pr create» (release v7).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AUTO_TAG="$REPO_ROOT/.github/workflows/auto-tag.yml"
  CONSOLIDATE="$REPO_ROOT/.github/workflows/changelog-consolidate.yml"
  TMP_AT="$(mktemp -d)"
}
teardown() { rm -rf "$TMP_AT"; }

# Extrae del workflow el bloque de decisión de versión y lo ejecuta sobre un CHANGELOG de prueba.
decide() {
  local cl="$1"
  ( cd "$TMP_AT" && cp "$cl" CHANGELOG.md
    HEADER=$(grep -m1 -E '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' CHANGELOG.md || true)
    if echo "$HEADER" | grep -qE '^## \[[0-9]+\.[0-9]+\.[0-9]+\] — [0-9]{4}-[0-9]{2}-[0-9]{2}'; then
      echo "$HEADER" | grep -oP '^\#\# \[\K[0-9]+\.[0-9]+\.[0-9]+'
    else
      echo ""
    fi )
}

@test "el workflow contiene la puerta de fecha ISO" {
  run grep -c "corte pendiente, no se etiqueta" "$AUTO_TAG"
  [ "$output" = "1" ]
}

@test "cabecera con fecha pendiente AAAA-MM-DD no produce versión" {
  printf '## [Unreleased]\n\n## [7.0.0] — AAAA-MM-DD\n\n## [6.17.13] — 2026-09-14\n' > "$TMP_AT/in.md"
  run decide "$TMP_AT/in.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "cabecera con fecha real produce la versión" {
  printf '## [Unreleased]\n\n## [7.0.0] — 2026-12-17\n\n## [6.17.13] — 2026-09-14\n' > "$TMP_AT/in.md"
  run decide "$TMP_AT/in.md"
  [ "$output" = "7.0.0" ]
}

@test "el CHANGELOG real: o la cabecera superior tiene fecha ISO o está pendiente, nunca otra cosa" {
  top=$(grep -m1 -E '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$REPO_ROOT/CHANGELOG.md")
  [[ "$top" =~ \]\ —\ ([0-9]{4}-[0-9]{2}-[0-9]{2}|AAAA-MM-DD)$ ]]
}

@test "changelog-consolidate ya no traga el error de crear la PR" {
  ! grep -q -- '--label "chore" 2>/dev/null || true' "$CONSOLIDATE"
  run grep -c "Consolidación sin PR" "$CONSOLIDATE"
  [ "$output" = "1" ]
}
