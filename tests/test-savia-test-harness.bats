#!/usr/bin/env bats

setup() {
  root="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  work="$BATS_TEST_TMPDIR/harness"
  mkdir -p "$work/scenarios" "$work/bin"
  cp "$root"/docker/savia-test/{harness.sh,engines.sh,report-gen.sh} "$work/"
  printf '## Step 1\n- **Role**: tester\n- **Command**: test\n```prompt\nhola\n```\n' > "$work/scenarios/example.md"
}

@test "rechaza modo desconocido antes de ejecutar" {
  run bash "$work/harness.sh" livee example
  [ "$status" -ne 0 ]
  [ ! -d "$work/output" ]
}

@test "mock válido ejecuta un paso" {
  run bash "$work/harness.sh" mock example
  [ "$status" -eq 0 ]
  [[ "$output" == *'Total: 1'* ]]
}

@test "rechaza ejecución sin escenarios ni pasos" {
  rm "$work/scenarios/example.md"
  run bash "$work/harness.sh" mock
  [ "$status" -ne 0 ]
  printf '# sin pasos\n' > "$work/scenarios/empty.md"
  run bash "$work/harness.sh" mock empty
  [ "$status" -ne 0 ]
}

@test "live exige resultado JSON explícito y exitoso" {
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$FAKE_RESPONSE"\n' > "$work/bin/claude"
  chmod +x "$work/bin/claude"
  export PATH="$work/bin:$PATH"
  for FAKE_RESPONSE in 'not-json' '{}' '{"type":"result","subtype":"error_max_turns","is_error":true}' '{"type":"result","subtype":"success"}' ; do
    export FAKE_RESPONSE
    run bash "$work/harness.sh" live example
    [ "$status" -ne 0 ]
  done
  export FAKE_RESPONSE='{"type":"result","subtype":"success","is_error":false,"usage":{"input_tokens":1,"output_tokens":2}}'
  run bash "$work/harness.sh" live example
  [ "$status" -eq 0 ]
}
