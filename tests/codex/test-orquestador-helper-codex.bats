#!/usr/bin/env bats

setup() {
  TEST_ROOT="$(mktemp -d "${BATS_TEST_TMPDIR}/orquestador-helper.XXXXXX")"
  HELPER="$BATS_TEST_DIRNAME/../../scripts/savia-orchestrator-helper.sh"
  mkdir -p "$TEST_ROOT/project/scripts" "$TEST_ROOT/project/.claude/agents"
  cp "$HELPER" "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh"
  cat > "$TEST_ROOT/project/scripts/savia-env.sh" <<'SH'
#!/usr/bin/env bash
printf 'no\n'
SH
  chmod +x "$TEST_ROOT/project/scripts/savia-env.sh"
}

teardown() {
  rm -rf "$TEST_ROOT"
}

@test "1: el entorno no redirige savia-env fuera del repo del helper" {
  mkdir -p "$TEST_ROOT/poison/scripts"
  MARKER="$TEST_ROOT/poison-was-run"
  cat > "$TEST_ROOT/poison-env.sh" <<SH
#!/usr/bin/env bash
touch '$MARKER'
printf 'yes\\n'
SH
  chmod +x "$TEST_ROOT/poison-env.sh"
  run env PROJECT_ROOT="$TEST_ROOT/poison" SAVIA_HELPER_TRUST_PROJECT_ROOT=1 HOME="$TEST_ROOT/poison" PATH="$PATH" \
    ENV_SCRIPT="$TEST_ROOT/poison-env.sh" bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" mode
  [ "$status" -eq 0 ]
  [ "$output" = "single-shot" ]
  [ ! -e "$MARKER" ]
}

@test "2a: inline-prompt rechaza componentes .." {
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" inline-prompt ../outside
  [ "$status" -ne 0 ]
}

@test "2b: inline-prompt rechaza ruta absoluta fuera del repo" {
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" inline-prompt "$TEST_ROOT/external"
  [ "$status" -ne 0 ]
}

@test "2c: inline-prompt rechaza symlink a fichero externo" {
  printf '%s\n' 'secreto' > "$TEST_ROOT/external.md"
  ln -s "$TEST_ROOT/external.md" "$TEST_ROOT/project/.claude/agents/escape.md"
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" inline-prompt escape
  [ "$status" -ne 0 ]
}

@test "3: un fichero de estado symlink no permite escribir en su destino" {
  printf '%s\n' 'original' > "$TEST_ROOT/state-destination"
  ln -s "$TEST_ROOT/state-destination" "$TEST_ROOT/project/state.json"
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" wrap example "$TEST_ROOT/project/state.json"
  [ "$status" -ne 0 ]
  [ "$(cat "$TEST_ROOT/state-destination")" = "original" ]
}

@test "4: --dry-run no crea ni modifica archivos" {
  before="$(find "$TEST_ROOT/project" -printf '%P %y %s %T@\n' | sort)"
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" --dry-run
  [ "$status" -eq 0 ]
  after="$(find "$TEST_ROOT/project" -printf '%P %y %s %T@\n' | sort)"
  [ "$after" = "$before" ]
}

@test "5: inline-prompt emite exactamente el cuerpo sin frontmatter" {
  cat > "$TEST_ROOT/project/.claude/agents/example.md" <<'MD'
---
name: example
---
Prompt exacto.
Segunda línea.
MD
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" inline-prompt example
  [ "$status" -eq 0 ]
  [ "$output" = $'Prompt exacto.\nSegunda línea.' ]
}
