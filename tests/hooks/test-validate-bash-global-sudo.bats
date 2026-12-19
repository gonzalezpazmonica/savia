#!/usr/bin/env bats
# Ref: docs/rules/domain/autonomous-safety.md — «sudo» no se esquiva encadenado, con prefijo ni en subshell
#
# El hook bloqueaba `sudo` solo al principio de la orden: `true && sudo …`, `LANG=C sudo …` o
# `echo $(sudo …)` pasaban (también en el puerto TS). Una mención dentro de un echo sigue pasando.

setup() {
  TMPDIR=$(mktemp -d)
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="$REPO_ROOT/.opencode/hooks/validate-bash-global.sh"
}

teardown() {
  rm -rf "$TMPDIR"
}

run_cmd() {
  local input
  input=$(jq -nc --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}')
  run bash -c "printf '%s' '$input' | CLAUDE_PROJECT_DIR='$REPO_ROOT' bash '$HOOK'"
}

@test "target has safety flags" {
  grep -q "set -uo pipefail" "$HOOK"
}

@test "BLOCKS sudo at the start (unchanged)" {
  run_cmd 'sudo apt install x'
  [ "$status" -eq 2 ]
  [[ "$output" == *"sudo"* ]]
}

@test "BLOCKS sudo after a separator" {
  run_cmd 'true && sudo apt install x'
  [ "$status" -eq 2 ]
  run_cmd 'ls; sudo rm a'
  [ "$status" -eq 2 ]
}

@test "BLOCKS sudo with an environment prefix" {
  run_cmd 'LANG=C sudo apt install x'
  [ "$status" -eq 2 ]
  [[ "$output" == *"BLOQUEADO"* ]]
}

@test "BLOCKS sudo inside a subshell" {
  run_cmd 'echo $(sudo cat /etc/shadow)'
  [ "$status" -eq 2 ]
  run_cmd '(sudo id)'
  [ "$status" -eq 2 ]
}

@test "mention inside an echo passes" {
  run_cmd 'echo "usa sudo solo con permiso"'
  [ "$status" -eq 0 ]
}

@test "a word that only contains sudo passes" {
  run_cmd 'ls pseudocode/'
  [ "$status" -eq 0 ]
}

@test "normal command with an environment prefix passes" {
  run_cmd 'LANG=C ls -la'
  [ "$status" -eq 0 ]
}

@test "boundary: sudo as the last token without arguments is still blocked" {
  run_cmd 'true && sudo'
  [ "$status" -eq 2 ]
}

@test "large: a long chain before sudo is still blocked" {
  run_cmd 'cd /tmp && ls && pwd && echo ok && sudo id'
  [ "$status" -eq 2 ]
  [[ "$output" == *"BLOQUEADO"* ]]
}

@test "edge: empty command passes" {
  run_cmd ''
  [ "$status" -eq 0 ]
}

# SE-510 D3.5 (2026-12-01): el gate de paridad halló que el guard TS bloquea «sudo» dentro de un
# envoltorio limpio de sandbox (unwrapSandbox, #1237) y el hook bash no. Las órdenes llevan comillas
# simples: la entrada va por fichero, no por run_cmd.
run_cmd_file() {
  jq -nc --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}' >"$TMPDIR/in.json"
  run bash -c "CLAUDE_PROJECT_DIR='$REPO_ROOT' bash '$HOOK' <'$TMPDIR/in.json'"
}
BWRAP="bwrap --new-session --die-with-parent --unshare-net --bind /tmp/x /tmp/x bash -c"

@test "BLOCKS sudo inside a clean sandbox wrapper (parity with the TS guard)" {
  run_cmd_file "$BWRAP 'sudo apt install x'"
  [ "$status" -eq 2 ]
  [[ "$output" == *"sudo"* ]]
  run_cmd_file "$BWRAP 'LANG=C sudo apt install x'"
  [ "$status" -eq 2 ]
}

@test "a clean sandbox wrapper around a harmless command passes" {
  run_cmd_file "$BWRAP 'ls -la'"
  [ "$status" -eq 0 ]
  run_cmd_file "$BWRAP 'echo \"no uses sudo\"'"
  [ "$status" -eq 0 ]
}

@test "edge: a wrapper with trailing text is not unwrapped, and sudo there is still caught" {
  run_cmd_file "$BWRAP 'echo hola'; sudo x"
  [ "$status" -eq 2 ]
}
