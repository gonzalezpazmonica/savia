#!/usr/bin/env bats
# BATS tests de los autoregeneradores (AUD14): INDEX.md de propuestas y AGENTS.md.
# Las aserciones viven en tests/test_autoregeneradores_seguridad.py; esta suite
# las engancha a la CI, que solo recorre tests/*.bats y tests/python/.
# Ref: docs/specs-archive/2026/SE-222-okf-adoptable-patterns.md

SCRIPT="scripts/propuestas-index-gen.sh"

setup() {
  set -uo pipefail
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # Rutas literales: ci-bats-deps.sh selecciona esta suite cuando cambian.
  INDEX_GEN="$REPO_ROOT/scripts/propuestas-index-gen.sh"
  HOOK_REGEN="$REPO_ROOT/.claude/hooks/agents-md-auto-regenerate.sh"
  AGENTS_GEN="$REPO_ROOT/scripts/agents-md-generate.sh"
  SAFE_LOG="$REPO_ROOT/scripts/agents-md-safe-log.py"
  SUITE="$REPO_ROOT/tests/test_autoregeneradores_seguridad.py"
  TMP="$(mktemp -d "$BATS_TEST_TMPDIR/aud14.XXXXXX")"
}

teardown() {
  cd "$REPO_ROOT"
}

@test "autoregeneradores: la suite de seguridad pasa entera y sin saltos" {
  cd "$REPO_ROOT"
  run python3 -m unittest "$SUITE"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
  [[ "$output" != *"skipped"* ]]
}

@test "autoregeneradores: la suite cruzada de Codex pasa entera" {
  run env PYTHONDONTWRITEBYTECODE=1 python3 "$REPO_ROOT/tests/test_autoregeneradores_codex.py"
  [ "$status" -eq 0 ]
  [[ "$output" != *"FAIL "* ]]
}

@test "autoregeneradores: el registrador guarda lo que recibe" {
  run bash -c 'printf registro | python3 "$0" "$1"' "$SAFE_LOG" "$TMP"
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP/output/agent-runs/agents-md-regen.log")" = "registro" ]
}

@test "autoregeneradores: error si el registrador no tiene raiz (nonexistent)" {
  run bash -c 'printf x | python3 "$0" "$1"' "$SAFE_LOG" "$TMP/nonexistent"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot write log"* ]]
}

@test "autoregeneradores: entrada vacia (empty) crea un registro vacio" {
  run bash -c 'python3 "$0" "$1" </dev/null' "$SAFE_LOG" "$TMP"
  [ "$status" -eq 0 ]
  [ ! -s "$TMP/output/agent-runs/agents-md-regen.log" ]
}

@test "autoregeneradores: el indice falla con directorio de propuestas ausente" {
  run env PROPUESTAS_DIR_OVERRIDE="$TMP/nonexistent" bash "$INDEX_GEN" --dry-run
  [ "$status" -eq 2 ]
  [[ "$output" == *"not found"* ]]
}

@test "autoregeneradores: get_field y normalize_status sobre un frontmatter limite (boundary)" {
  printf -- '---\nspec_id: SE-009\nstatus: aprobado\n---\n' > "$TMP/SE-009.md"
  : > "$TMP/SE-010-empty.md"
  run env PROPUESTAS_DIR_OVERRIDE="$TMP" bash "$INDEX_GEN" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"## APPROVED (1)"* ]]
  [[ "$output" == *"**Total specs**: 1"* ]]
}

@test "autoregeneradores: usage rechaza un argumento invalido" {
  run bash "$INDEX_GEN" --inventado
  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown arg"* ]]
}

@test "autoregeneradores: generate_index aplica clean_cell y es zero-diff al repetir" {
  printf -- '---\nspec_id: SE-011\ntitle: a|<b>\n---\n' > "$TMP/SE-011.md"
  run env PROPUESTAS_DIR_OVERRIDE="$TMP" bash "$INDEX_GEN"
  [ "$status" -eq 0 ]
  grep -qF '| SE-011 | a-&lt;b> |' "$TMP/INDEX.md"
  run env PROPUESTAS_DIR_OVERRIDE="$TMP" bash "$INDEX_GEN"
  [ "$status" -eq 0 ]
  [[ "$output" == "Unchanged: "* ]]
}

@test "autoregeneradores: generadores con set -u y sintaxis valida" {
  grep -q '^set -uo pipefail' "$INDEX_GEN"
  grep -q '^set -uo pipefail' "$AGENTS_GEN"
  bash -n "$HOOK_REGEN"
  bash -n "$INDEX_GEN"
  bash -n "$AGENTS_GEN"
}
