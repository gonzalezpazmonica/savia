#!/usr/bin/env bats
# Enlace del guard de cúpulas (SE-436 S5 / §5) en Claude Code: el matcher que declara
# .claude/settings.json, el que documenta la cabecera del hook y el pin de contrato van juntos.
# Revisión r1 de agent/fix-20261128-vaults-soberania (P1-1, P1-2): el matcher pasó a incluir
# mcp__savia-vaults__.* sin actualizar la cabecera ni el pin settings-hooks.
# Ref: docs/specs/SE-436-savia-space-projects-and-domes.spec.md

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  SETTINGS="$REPO_ROOT/.claude/settings.json"
}

settings_matcher() {
  python3 - "$SETTINGS" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for entry in data["hooks"]["PreToolUse"]:
    for h in entry.get("hooks", []):
        if h.get("command", "").endswith("/dome-guard.sh"):
            print(entry["matcher"]); sys.exit(0)
sys.exit(1)
PY
}

@test "settings.json engancha el guard de cúpulas a las tools MCP de SaviaVaults" {
  run settings_matcher
  [ "$status" -eq 0 ]
  [[ "$output" == *"mcp__savia-vaults__.*"* ]]
}

@test "la cabecera Matcher de dome-guard.sh coincide con el matcher de settings.json" {
  run settings_matcher
  [ "$status" -eq 0 ]
  expected="$output"
  header="$(sed -n 's/^# Matcher: //p' "$HOOK" | head -1)"
  [ -n "$header" ]
  [ "$header" = "$expected" ]
}

@test "el pin de contrato settings-hooks está al día con settings.json" {
  run bash "$REPO_ROOT/scripts/contract-pin.sh" check settings-hooks --path "$SETTINGS"
  [ "$status" -eq 0 ]
}
