#!/usr/bin/env bats
# Revisión r1 integra-20261208-0216 P2-1: el recuento de casos del fragmento
# CHANGELOG debe coincidir con los @test reales de la suite.

@test "CHANGELOG lint-skill-shell-injection: el recuento de casos coincide con la suite" {
  local root frag suite declared actual
  root="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  frag="$root/CHANGELOG.d/20261205-lint-skill-shell-injection.md"
  suite="$root/tests/test-lint-skill-shell-injection.bats"
  declared="$(grep -oE '[0-9]+ casos' "$frag" | head -1 | grep -oE '[0-9]+')"
  actual="$(grep -c '^@test ' "$suite")"
  [ -n "$declared" ]
  [ "$declared" -eq "$actual" ]
}
