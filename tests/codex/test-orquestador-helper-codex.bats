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

@test "1: PROJECT_ROOT del entorno no redirige savia-env fuera del repo del helper" {
  MARKER="$TEST_ROOT/poison-was-run"
  mkdir -p "$TEST_ROOT/poison/scripts"
  cat > "$TEST_ROOT/poison/scripts/savia-env.sh" <<SH
#!/usr/bin/env bash
touch '$MARKER'
printf 'yes\\n'
SH
  chmod +x "$TEST_ROOT/poison/scripts/savia-env.sh"
  run env PROJECT_ROOT="$TEST_ROOT/poison" bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" mode
  [ "$status" -eq 0 ]
  [ "$output" = "single-shot" ]
  [ ! -e "$MARKER" ]
}

@test "2a: inline-prompt rechaza componentes .. aunque el objetivo exista" {
  printf '%s\n' 'FUGA' > "$TEST_ROOT/project/.claude/outside.md"
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" inline-prompt ../outside
  [ "$status" -eq 2 ]
  [[ "$output" == *"invalid agent name"* ]]
  [[ "$output" != *"FUGA"* ]]
}

@test "2b: inline-prompt rechaza ruta absoluta aunque el objetivo exista" {
  mkdir -p "$TEST_ROOT/project/.claude/agents$TEST_ROOT"
  printf -- '---\n---\nFUGA\n' > "$TEST_ROOT/project/.claude/agents$TEST_ROOT/external.md"
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" inline-prompt "$TEST_ROOT/external"
  [ "$status" -eq 2 ]
  [[ "$output" == *"invalid agent name"* ]]
  [[ "$output" != *"FUGA"* ]]
}

@test "2d: nombre invalido se rechaza como invalido, no como inexistente" {
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" inline-prompt ../nope
  [ "$status" -eq 2 ]
  [[ "$output" == *"invalid agent name"* ]]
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

# Caso discutido: --dry-run NO es parte del contrato (ni de la ayuda). Se fija el
# comportamiento real: subcomando desconocido, status 2, sin tocar el arbol.
@test "4: --dry-run no es subcomando del contrato: status 2 y no modifica archivos" {
  before="$(find "$TEST_ROOT/project" -printf '%P %y %s %T@\n' | sort)"
  run bash "$TEST_ROOT/project/scripts/savia-orchestrator-helper.sh" --dry-run
  [ "$status" -eq 2 ]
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
