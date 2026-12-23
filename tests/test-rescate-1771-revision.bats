#!/usr/bin/env bats
# test-rescate-1771-revision.bats — hallazgos de la revisión r1 del rescate de la PR #1771
# Ref: scripts/sonora-tests.sh, CHANGELOG.d/20261218-rescate-1771-sonora-tests-local.md,
#      tests/test-sonora-tests.bats, docs/propuestas/{planning.d,LOG.d}

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/sonora-tests.sh"
FRAGMENT="$REPO_ROOT/CHANGELOG.d/20261218-rescate-1771-sonora-tests-local.md"
SONORA_BATS="$REPO_ROOT/tests/test-sonora-tests.bats"
PROPUESTAS="$REPO_ROOT/docs/propuestas"

setup() {
  TMP="$(mktemp -d)"
  mkdir -p "$TMP/bin"
  # La consolidación borra el fragmento y pasa sus 4 viñetas a CHANGELOG.md.
  CHANGELOG="$FRAGMENT"
  if [ ! -f "$FRAGMENT" ]; then
    CHANGELOG="$TMP/entrada.md"
    grep -A3 -m1 'Rescate de la PR #1771' "$REPO_ROOT/CHANGELOG.md" > "$CHANGELOG" || true
  fi
}

teardown() {
  rm -rf "$TMP"
}

fake_node() {
  printf '#!/usr/bin/env bash\necho "%s"\n' "$1" > "$TMP/bin/node"
  chmod +x "$TMP/bin/node"
}

@test "P2-1 CHANGELOG: no afirma que el workflow o push-pr.sh queden fuera de la rama" {
  [ -f "$REPO_ROOT/.github/workflows/sonora-tests.yml" ]
  run grep -q 'no van en esta rama' "$CHANGELOG"
  [ "$status" -ne 0 ]
  run grep -q 'quedan como parche' "$CHANGELOG"
  [ "$status" -ne 0 ]
  grep -q 'sonora-tests.yml' "$CHANGELOG"
  grep -q 'tier 4' "$CHANGELOG"
}

# Árbol de mentira tal como queda tras consolidar: sin fragmento, el texto en CHANGELOG.md.
consolidated_tree() {
  mkdir -p "$TMP/repo/tests" "$TMP/repo/CHANGELOG.d" "$TMP/repo/.github/workflows"
  cp "$BATS_TEST_FILENAME" "$TMP/repo/tests/consolidado.bats"
  : > "$TMP/repo/.github/workflows/sonora-tests.yml"
  printf '%s\n' '## [9.9.9]' '' '### Added' '' "$@" '- Otra entrada.' > "$TMP/repo/CHANGELOG.md"
}

@test "P2-1 CHANGELOG: sigue comprobando tras consolidar el fragmento" {
  consolidated_tree '- Rescate de la PR #1771: tests de Sonora.' '- Evidencia.' \
    '- El workflow sonora-tests.yml es tier 4 y SÍ va en esta rama.' '- Node.'
  run bats --filter '^P2-1 CHANGELOG: no afirma' "$TMP/repo/tests/consolidado.bats"
  [ "$status" -eq 0 ]
}

@test "P2-1 CHANGELOG: tras consolidar, una entrada que miente sigue fallando" {
  consolidated_tree '- Rescate de la PR #1771: tests de Sonora.' '- Evidencia.' \
    '- El workflow sonora-tests.yml (tier 4): no van en esta rama.' '- Node.'
  run bats --filter '^P2-1 CHANGELOG: no afirma' "$TMP/repo/tests/consolidado.bats"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not ok 1 P2-1"* ]]
  [[ "$output" != *"No such file"* ]]
}

@test "CHANGELOG: describe el cambio, no el reparto del trabajo ni el encargo de revisión" {
  grep -q 'Rescate de la PR #1771' "$CHANGELOG"
  run grep -Eq 'orquestadora|trabajador|revisión humana debe|la PR debe' "$CHANGELOG"
  [ "$status" -eq 1 ]
}

@test "P2-2 cabecera de test-sonora-tests.bats: no dice que el workflow viaja aparte" {
  run grep -q 'viaja aparte' <(head -8 "$SONORA_BATS")
  [ "$status" -ne 0 ]
}

@test "P2-3 sonora-tests.sh frontend: falla pronto y claro con node < 22.19" {
  fake_node "v22.14.0"
  run env PATH="$TMP/bin:$PATH" SONORA_PNPM=true bash "$SCRIPT" frontend
  [ "$status" -ne 0 ]
  [[ "$output" == *"22.19"* ]]
  [[ "$output" == *"node"* ]]
  # falla antes de instalar nada
  [[ "$output" != *"frozen-lockfile"* ]]
}

@test "P2-3 sonora-tests.sh frontend: node 22.19 o superior pasa la comprobación" {
  fake_node "v22.19.0"
  run env PATH="$TMP/bin:$PATH" SONORA_PNPM=true bash "$SCRIPT" frontend
  [ "$status" -eq 0 ]
  fake_node "v24.1.0"
  run env PATH="$TMP/bin:$PATH" SONORA_PNPM=true bash "$SCRIPT" frontend
  [ "$status" -eq 0 ]
}

@test "P2-3 sonora-tests.sh frontend: node ausente o ilegible falla cerrado" {
  fake_node "no-es-una-version"
  run env PATH="$TMP/bin:$PATH" SONORA_PNPM=true bash "$SCRIPT" frontend
  [ "$status" -ne 0 ]
  [[ "$output" == *"22.19"* ]]
}

@test "P2-5 planning.d: SE-308 y SE-312 tienen su entrada en LOG.d con cabecera válida" {
  for id in SE-308 SE-312; do
    [ -f "$PROPUESTAS/planning.d/$id.json" ]
    f="$PROPUESTAS/LOG.d/$id-PROPOSED.md"
    [ -f "$f" ]
    head -1 "$f" | grep -Eq "^## [0-9]{4}-[0-9]{2}-[0-9]{2} $id PROPOSED$"
  done
}
