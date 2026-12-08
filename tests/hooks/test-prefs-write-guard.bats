#!/usr/bin/env bats
# Reglas deny de Edit/Write/MultiEdit sobre ~/.savia/preferences.yaml (HOLD de Codex en #1796).
#
# El guard Bash que bloqueaba las escrituras de ese fichero se retiró: bloquear cada vía de
# escritura es una carrera de regex que no se gana con el agente corriendo con el mismo UID.
# La autoridad de la revisora ya no sale del fichero sino de GitHub (G2, ver
# tests/test-g2-github-reviewer.bats). Las reglas deny se quedan porque son baratas y no
# estorban. Ref: docs/migracion-revisora-fuera-workspace.md

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SETTINGS="$REPO_ROOT/.claude/settings.json"
}

@test "deny: Edit y Write sobre preferences.yaml en forma ~ y absoluta //**/" {
  for r in 'Edit(~/.savia/preferences.yaml)' 'Write(~/.savia/preferences.yaml)' \
           'Edit(//**/.savia/preferences.yaml)' 'Write(//**/.savia/preferences.yaml)'; do
    jq -e --arg r "$r" '.permissions.deny // [] | index($r)' "$SETTINGS" >/dev/null || { echo "falta deny: $r"; return 1; }
  done
}

@test "deny: cubre también MultiEdit" {
  for r in 'MultiEdit(~/.savia/preferences.yaml)' 'MultiEdit(//**/.savia/preferences.yaml)'; do
    jq -e --arg r "$r" '.permissions.deny // [] | index($r)' "$SETTINGS" >/dev/null || { echo "falta deny: $r"; return 1; }
  done
}

@test "sin guard Bash: el hook ya no conoce el fichero de preferencias ni su juez" {
  ! grep -q 'prefs_write_guard' "$REPO_ROOT/.claude/hooks/validate-bash-global.sh"
  ! grep -q 'prefs_write_guard' "$REPO_ROOT/.opencode/plugins/guards/validate-bash-global.ts"
  [ ! -e "$REPO_ROOT/scripts/lib/prefs_write_guard.py" ]
}

@test "persona: savia-setup.sh fuera de Claude Code sigue funcionando" {
  H="$(mktemp -d)"
  run env SAVIA_HOME_OVERRIDE="$H" bash "$REPO_ROOT/scripts/savia-setup.sh" --check
  [[ "$output" != *BLOQUEADO* ]]
  rm -rf "$H"
}
