#!/usr/bin/env bats
# Guard de escritura de ~/.savia/preferences.yaml (HOLD de Codex en #1796, P1 de G2).
# G2 de pre-tribunal-gates.sh acepta como revisora lo que diga ese fichero; un agente con el mismo UID
# lo puede escribir. Aquí se cierran las vías de un agente: reglas deny para Edit/Write, el hook Bash
# (validate-bash-global.sh, que usa scripts/lib/prefs_write_guard.py) y la ausencia de efecto sobre la
# persona que ejecuta la orden fuera de Claude Code. La misma tabla de casos la usa el port TS.
# Ref: docs/migracion-revisora-fuera-workspace.md

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="$REPO_ROOT/.claude/hooks/validate-bash-global.sh"
  CASES="$BATS_TEST_DIRNAME/fixtures/prefs-write-guard-cases.json"
  SETTINGS="$REPO_ROOT/.claude/settings.json"
  unset SAVIA_HOOK_PROFILE
}

hook_rc() { # orden -> exit code del hook con esa orden
  local payload
  payload=$(jq -cn --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}')
  printf '%s' "$payload" | CLAUDE_PROJECT_DIR="$REPO_ROOT" bash "$HOOK" >/dev/null 2>&1
  echo $?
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

@test "hook: cada via de escritura se bloquea (exit 2)" {
  fails=""
  while IFS= read -r cmd; do
    [[ "$(hook_rc "$cmd")" == "2" ]] || fails+="$cmd"$'\n'
  done < <(jq -r '.block[]' "$CASES")
  [[ -z "$fails" ]] || { echo "NO bloqueadas:"; echo "$fails"; return 1; }
}

@test "hook: lecturas y ordenes ajenas pasan (exit 0)" {
  fails=""
  while IFS= read -r cmd; do
    [[ "$(hook_rc "$cmd")" == "0" ]] || fails+="$cmd"$'\n'
  done < <(jq -r '.allow[]' "$CASES")
  [[ -z "$fails" ]] || { echo "bloqueadas sin motivo:"; echo "$fails"; return 1; }
}

@test "hook: el motivo del bloqueo nombra preferences.yaml" {
  payload=$(jq -cn '{tool_name:"Bash",tool_input:{command:"echo x > ~/.savia/preferences.yaml"}}')
  run bash -c "printf '%s' '$payload' | CLAUDE_PROJECT_DIR='$REPO_ROOT' bash '$HOOK'"
  [ "$status" -eq 2 ]
  [[ "$output" == *preferences.yaml* ]]
}

@test "persona: savia-setup.sh fuera de Claude Code no depende del guard" {
  # El hook solo ve ordenes de agentes; la persona ejecuta con ! o en su terminal y el script no pasa por el hook.
  H="$(mktemp -d)"
  run env SAVIA_HOME_OVERRIDE="$H" bash "$REPO_ROOT/scripts/savia-setup.sh" --check
  [[ "$output" != *BLOQUEADO* ]]
  rm -rf "$H"
}
