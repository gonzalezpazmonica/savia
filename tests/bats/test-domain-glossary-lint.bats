#!/usr/bin/env bats
# Lint de glosarios de dominio: cablea tests/test_domain_glossary_lint.py en la suite de CI.
# ci-bats-deps.sh mapea las rutas "$REPO_ROOT/..." de abajo: ci-select-bats elige este
# fichero cuando cambia el script o su test.

setup() {
  set -o pipefail
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/domain-glossary-lint.py"
  UNIT="$REPO_ROOT/tests/test_domain_glossary_lint.py"
}

@test "domain-glossary-lint: el script y su test existen" {
  [ -f "$SCRIPT" ]
  [ -f "$UNIT" ]
}

@test "domain-glossary-lint: los tests unitarios pasan" {
  cd "$REPO_ROOT"
  run python3 -m unittest tests/test_domain_glossary_lint.py
  [ "$status" -eq 0 ]
}
