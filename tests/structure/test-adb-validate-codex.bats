#!/usr/bin/env bats

# Cross-provider regression contract for android-adb-validate.sh.
# Each test uses a private HOME and invokes the hook through its stdin JSON protocol.

setup() {
  TEST_HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$TEST_HOME"
  HOOKS=("$BATS_TEST_DIRNAME/../../.opencode/hooks/android-adb-validate.sh")
  if [ -f "$BATS_TEST_DIRNAME/../../.claude/hooks/android-adb-validate.sh" ]; then
    HOOKS+=("$BATS_TEST_DIRNAME/../../.claude/hooks/android-adb-validate.sh")
  fi
}

teardown() {
  chmod -R u+rwx "$TEST_HOME"
}

invoke_hook() {
  local hook="$1" command="$2"
  printf '{"tool_input":{"command":%s}}' "$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$command")" \
    | HOME="$TEST_HOME" bash "$hook"
}

@test "deniega operaciones ADB registrables si logs es un fichero regular" {
  mkdir -p "$TEST_HOME/.claude"
  : > "$TEST_HOME/.claude/logs"

  for hook in "${HOOKS[@]}"; do
    run invoke_hook "$hook" 'adb devices'
    [ "$status" -eq 2 ]
  done
}

@test "deniega operaciones ADB registrables si el directorio de registro no es escribible" {
  mkdir -p "$TEST_HOME/.claude/logs"
  # Es el propio directorio de logs el que debe perder la escritura: quitarla al padre no impide
  # crear android-adb.log dentro de un logs/ ya existente.
  chmod 500 "$TEST_HOME/.claude/logs"

  for hook in "${HOOKS[@]}"; do
    run invoke_hook "$hook" 'adb devices'
    [ "$status" -eq 2 ]
  done
}

@test "bloquea ADB seguro cuando el registro falla por límite de escritura" {
  for hook in "${HOOKS[@]}"; do
    run env HOME="$TEST_HOME" bash -c 'ulimit -f 0; exec bash "$1"' _ "$hook" <<<'{"tool_input":{"command":"adb devices"}}'
    [ "$status" -eq 2 ]
  done
}

@test "bloquea ADB destructivo (RISKY) cuando el registro falla por límite de escritura" {
  for hook in "${HOOKS[@]}"; do
    run env HOME="$TEST_HOME" bash -c 'ulimit -f 0; exec bash "$1"' _ "$hook" <<<'{"tool_input":{"command":"adb shell pm uninstall com.example.app"}}'
    [ "$status" -eq 2 ]
  done
}

@test "la redirección del registro BLOCKED no lleva el sufijo 2>/dev/null || true repetido" {
  for hook in "${HOOKS[@]}"; do
    run grep -cE '\|\| true 2>/dev/null \|\| true' "$hook"
    [ "$output" = "0" ]
  done
}

@test "permite y registra una operación ADB permitida" {
  for hook in "${HOOKS[@]}"; do
    run invoke_hook "$hook" 'adb devices'
    [ "$status" -eq 0 ]
    grep -q 'SAFE | adb devices' "$TEST_HOME/.claude/logs/android-adb.log"
  done
}

@test "sigue bloqueando ADB destructivo" {
  for hook in "${HOOKS[@]}"; do
    run invoke_hook "$hook" 'adb shell rm -rf /data/local/tmp/x'
    [ "$status" -eq 2 ]
  done
}

@test "no permite rodear el bloqueo con separadores, sustitución o comillas" {
  local command
  for command in \
    'echo safe; adb shell rm -rf /data/local/tmp/x' \
    'echo $(adb shell rm -rf /data/local/tmp/x)' \
    '"adb" shell "rm -rf /data/local/tmp/x"'; do
    for hook in "${HOOKS[@]}"; do
      run invoke_hook "$hook" "$command"
      [ "$status" -eq 2 ]
    done
  done
}
