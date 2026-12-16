#!/usr/bin/env bats
# tests/test-enterprise-migrate-check-exit.bats
# Auditoría Codex lib/enterprise-helpers (P2): `check` con compatible=false
# debe salir con código distinto de 0. Único consumidor previo (SE-010-03)
# espera 0 solo con instalación compatible.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d "${TMPDIR:-/tmp}/ent-chk.XXXXXX")"
  mkdir -p "$T/.claude/enterprise/hooks"
  export CLAUDE_PROJECT_DIR="$T"
}

teardown() {
  [[ -n "${T:-}" && -d "$T" ]] && rm -rf "$T"
}

@test "check: manifiesto roto imprime compatible=false y sale distinto de 0" {
  echo '{broken' > "$T/.claude/enterprise/manifest.json"
  run bash "$REPO_ROOT/scripts/enterprise/enterprise-migrate.sh" check
  [ "$status" -ne 0 ]
  [[ "$output" == *'"compatible": false'* ]]
}

@test "check: instalación compatible sale con 0 (no regresión)" {
  unset CLAUDE_PROJECT_DIR
  run env CLAUDE_PROJECT_DIR="$REPO_ROOT" bash "$REPO_ROOT/scripts/enterprise/enterprise-migrate.sh" check
  [ "$status" -eq 0 ]
  [[ "$output" == *'"compatible": true'* ]]
}
