#!/usr/bin/env bats
# SE-453 S6 (review r1, P2-1): la lista de código de SH01 tiene UNA fuente, la librería bash.
# Estructural: el hook la carga y la usa; no puede volver a llevar una lista propia.
# HOOK_UNDER_TEST permite comprobar por mutación que cada test falla sin su garantía.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOK="${HOOK_UNDER_TEST:-$REPO/.claude/hooks/data-sovereignty-gate.sh}"
  LIB="$REPO/scripts/lib/sh01-code-allowlist.sh"
}

@test "la librería de SH01 existe y define la lista y la función de decisión" {
  [ -f "$LIB" ]
  grep -q '^SH01_CODE_PATTERNS=(' "$LIB"
  grep -q '^sh01_all_code_like()' "$LIB"
}

@test "el hook carga scripts/lib/sh01-code-allowlist.sh" {
  grep -qE '^[[:space:]]*SH01_LIB=.*scripts/lib/sh01-code-allowlist\.sh' "$HOOK"
  grep -qE 'source "\$SH01_LIB"' "$HOOK"
}

@test "el hook decide la rebaja con sh01_all_code_like de la librería" {
  grep -q 'sh01_all_code_like "\$RESULT"' "$HOOK"
}

@test "el hook no lleva una lista de código propia (NON_CODE, grep -v…iE, SH01_CODE_PATTERNS)" {
  run grep -nE 'NON_CODE|SH01_CODE_PATTERNS|grep -[a-zA-Z]*v[a-zA-Z]*E? .*(kwargs|timeout=|Exception)' "$HOOK"
  [ "$status" -eq 1 ]
}

@test "ningún otro fichero de hooks define SH01_CODE_PATTERNS" {
  run grep -rl 'SH01_CODE_PATTERNS=(' "$REPO/.claude/hooks"
  [ "$status" -eq 1 ]
}
