#!/usr/bin/env bats
# Ref: docs/rules/domain/autonomous-safety.md — HOLD de Codex sobre la PR #1775 (fusion 11), dos P1.
#
# P1-1: el respaldo de block-force-push buscaba `git push` contiguo; `git -C dir push --force` dentro de
#       un echo con tubería (`echo '…' | sh`) se ejecuta y pasaba. Las opciones globales de git
#       (-C, -c, --git-dir, --work-tree, --no-pager…) deben admitirse entre `git` y la subórden.
# P1-2: validate-bash-global solo desenvolvía `bwrap … bash -c '…'`; con comilla doble o `-lc` no.

setup() {
  TMPDIR=$(mktemp -d)
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  PUSH_HOOK="$REPO_ROOT/.opencode/hooks/block-force-push.sh"
  GLOBAL_HOOK="$REPO_ROOT/.opencode/hooks/validate-bash-global.sh"
}

teardown() {
  rm -rf "$TMPDIR"
}

# Entrada por fichero: las órdenes llevan comillas simples y dobles.
run_hook() {
  jq -nc --arg c "$2" '{tool_name: "Bash", tool_input: {command: $c}}' >"$TMPDIR/in.json"
  run bash -c "CLAUDE_PROJECT_DIR='$REPO_ROOT' bash '$1' <'$TMPDIR/in.json'"
}

@test "P1-1: echo con tuberia y git -C push --force se bloquea" {
  run_hook "$PUSH_HOOK" "echo 'git -C /tmp/x push --force origin feat' | sh"
  [ "$status" -eq 2 ]
}

@test "P1-1: otras opciones globales de git en el respaldo" {
  run_hook "$PUSH_HOOK" "echo 'git -c user.name=x push -f origin feat' | sh"
  [ "$status" -eq 2 ]
  run_hook "$PUSH_HOOK" "echo 'git --no-pager push origin main' | sh"
  [ "$status" -eq 2 ]
  run_hook "$PUSH_HOOK" "echo 'git --git-dir=/x/.git push +feat' | sh"
  [ "$status" -eq 2 ]
  run_hook "$PUSH_HOOK" "echo 'git -C /x push --delete origin main' | sh"
  [ "$status" -eq 2 ]
}

@test "P1-1: misma clase con reset --hard, checkout --force y rebase origin/main" {
  run_hook "$PUSH_HOOK" "echo 'git -C /x reset --hard HEAD~3' | sh"
  [ "$status" -eq 2 ]
  run_hook "$PUSH_HOOK" "echo 'git -C /x checkout --force main' | sh"
  [ "$status" -eq 2 ]
  run_hook "$PUSH_HOOK" "echo 'git -C /x rebase origin/main' | sh"
  [ "$status" -eq 2 ]
}

@test "P1-1: un push normal con -C dentro de un echo con tuberia bloquea (lista de permitidos, PR #1775)" {
  run_hook "$PUSH_HOOK" "echo 'git -C /tmp/x push origin feat' | sh"
  [ "$status" -eq 2 ]
  # la forma literal con -C sí pasa
  run_hook "$PUSH_HOOK" "git -C /tmp/x push origin agent/feat"
  [ "$status" -eq 0 ]
}

@test "P1-1: git -C push --force sin echo sigue bloqueado" {
  run_hook "$PUSH_HOOK" "git -C /tmp/x push --force origin feat"
  [ "$status" -eq 2 ]
}

@test "P1-2: sudo dentro de bwrap con bash -c y comilla doble se bloquea" {
  run_hook "$GLOBAL_HOOK" 'bwrap --new-session --die-with-parent --bind /a /a bash -c "sudo apt install x"'
  [ "$status" -eq 2 ]
  [[ "$output" == *"sudo"* ]]
}

@test "P1-2: sudo dentro de bwrap con -lc se bloquea (comilla simple y doble)" {
  run_hook "$GLOBAL_HOOK" "bwrap --bind /a /a bash -lc 'sudo apt install x'"
  [ "$status" -eq 2 ]
  run_hook "$GLOBAL_HOOK" 'bwrap --bind /a /a bash -lc "LANG=C sudo id"'
  [ "$status" -eq 2 ]
}

@test "P1-2: comilla doble con escapes se desenvuelve" {
  run_hook "$GLOBAL_HOOK" 'bwrap --bind /a /a sh -c "sudo echo \"hola\""'
  [ "$status" -eq 2 ]
}

@test "P1-2: envoltorio de comilla doble con orden inocua pasa" {
  run_hook "$GLOBAL_HOOK" 'bwrap --bind /a /a bash -c "ls -la"'
  [ "$status" -eq 0 ]
}
