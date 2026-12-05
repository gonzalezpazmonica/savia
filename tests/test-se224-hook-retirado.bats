#!/usr/bin/env bats
# SE-224 — el effort router esta retirado: ni script ni registro en ningun runtime.
# Hallazgo P0 de la revision r1: la spec decia RETIRED pero el hook seguia registrado.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
}

@test "el script output-effort-router.sh ya no existe" {
  [ ! -e "$REPO_ROOT/.claude/hooks/output-effort-router.sh" ]
}

@test "settings.json no registra el effort router" {
  run grep -F 'output-effort-router' "$REPO_ROOT/.claude/settings.json"
  [ "$status" -ne 0 ]
}

@test "savia.json (Copilot y otros runtimes) no registra el effort router" {
  run grep -F 'output-effort-router' "$REPO_ROOT/.github/hooks/savia.json"
  [ "$status" -ne 0 ]
}

@test "la tabla de enrutado PreToolUse no tiene fila del effort router" {
  run grep -F 'output-effort-router' "$REPO_ROOT/hooks/routing-pretooluse.tsv"
  [ "$status" -ne 0 ]
}

@test "la matriz de cobertura de hooks no lista el effort router" {
  run grep -F 'output-effort-router' "$REPO_ROOT/docs/hooks-coverage-matrix.md"
  [ "$status" -ne 0 ]
}

@test "ningun test vivo referencia el script retirado" {
  run grep -lF 'output-effort-router.sh"' "$REPO_ROOT/tests/test-se224-verbosity-sentinel.bats"
  [ "$status" -ne 0 ]
}

@test "el sentinel de la Slice 1 sigue registrado y presente (se conserva)" {
  [ -x "$REPO_ROOT/.claude/hooks/output-verbosity-sentinel.sh" ]
  run grep -F 'output-verbosity-sentinel' "$REPO_ROOT/.claude/settings.json"
  [ "$status" -eq 0 ]
}

@test "CLAUDE.md cuenta los hooks reales (drift check)" {
  run bash "$REPO_ROOT/scripts/claude-md-drift-check.sh"
  [ "$status" -eq 0 ]
}
