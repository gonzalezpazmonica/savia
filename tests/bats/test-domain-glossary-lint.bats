#!/usr/bin/env bats
# Lint de glosarios de dominio: cablea tests/test_domain_glossary_lint.py en la suite de CI.
# ci-select-bats elige este fichero cuando cambia scripts/domain-glossary-lint.py o su test.

setup() {
  set -o pipefail
  cd "$BATS_TEST_DIRNAME/../.."
}

@test "domain-glossary-lint: el script existe" {
  [ -f scripts/domain-glossary-lint.py ]
  [ -f tests/test_domain_glossary_lint.py ]
}

@test "domain-glossary-lint: los tests unitarios pasan" {
  run python3 -m unittest tests/test_domain_glossary_lint.py
  [ "$status" -eq 0 ]
}
