#!/usr/bin/env bats
# r1 P2-1: la directiva `# shellcheck source=/dev/null` debe quedar justo encima de la línea que
# hace `source "$SH01_LIB"`; shellcheck la aplica al comando siguiente y, desplazada por los
# comentarios S27, dejaba de cubrir el source.

HOOK=".claude/hooks/data-sovereignty-gate.sh"

setup() { cd "$BATS_TEST_DIRNAME/.."; }

@test "la directiva shellcheck precede inmediatamente al source de SH01_LIB" {
  local n
  n=$(grep -n 'source "\$SH01_LIB"' "$HOOK" | head -1 | cut -d: -f1)
  [ -n "$n" ]
  # La línea anterior al `if` que contiene el source es la directiva.
  prev=$(sed -n "$((n-1))p" "$HOOK")
  [[ "$prev" == *"shellcheck source=/dev/null"* ]]
}
