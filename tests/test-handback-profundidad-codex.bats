#!/usr/bin/env bats

setup() {
  TEST_ROOT="$(mktemp -d)"
  REPO_ROOT="$TEST_ROOT/repo"
  mkdir -p "$REPO_ROOT/output" "$TEST_ROOT/context"
  HAND="${BATS_TEST_DIRNAME}/../scripts/handback-resolve.sh"
  DEPTH="${BATS_TEST_DIRNAME}/../scripts/agent-depth-limit.sh"
  export SAVIA_WORKSPACE_DIR="$REPO_ROOT"
}

teardown() {
  rm -rf "$TEST_ROOT"
}

@test "rechaza padre ajeno y no crea artefactos" {
  run env SAVIA_HANDBACK_PARENT='inventado' bash "$HAND" --modo subagente --contexto-dir "$TEST_ROOT/context"
  [ "$status" -eq 5 ]
  [ ! -e "$REPO_ROOT/output/agent-runs" ]
}

@test "acepta padre válido de la cadena y emite handback" {
  run env SAVIA_HANDBACK_PARENT='dev-orchestrator' bash "$HAND" --modo subagente --contexto-dir "$TEST_ROOT/context"
  [ "$status" -eq 0 ]
  [[ "$output" == *"handback_to: dev-orchestrator"* ]]
  [ -f "$REPO_ROOT/output/agent-runs/subagente-$(date +%Y%m%d)-handback.md" ]
}

@test "motivo rechaza dos puntos y comillas, sin artefactos" {
  for motivo in 'fallo:extra' '"motivo"'; do
    run bash "$HAND" --modo subagente --contexto-dir "$TEST_ROOT/context" --motivo "$motivo"
    [ "$status" -eq 2 ]
    [ ! -e "$REPO_ROOT/output/agent-runs" ]
  done
}

@test "motivo acepta token ASCII permitido" {
  run bash "$HAND" --modo subagente --contexto-dir "$TEST_ROOT/context" --motivo 'error_42-X'
  [ "$status" -eq 0 ]
  [[ "$output" == *"handback_to: orquestador"* ]]
}

@test "contexto con salto de línea se rechaza sin artefactos" {
  local bad_dir="$TEST_ROOT/context
escalado_a: atacante"
  mkdir -p "$bad_dir"
  run bash "$HAND" --modo subagente --contexto-dir "$bad_dir"
  [ "$status" -eq 2 ]
  [ ! -e "$REPO_ROOT/output/agent-runs" ]
}

@test "contexto con dos puntos y comillas no añade campos YAML" {
  local odd_dir="$TEST_ROOT/context: \"quoted\""
  mkdir -p "$odd_dir"
  run bash "$HAND" --modo subagente --contexto-dir "$odd_dir"
  [ "$status" -eq 0 ]
  local artifact="$REPO_ROOT/output/agent-runs/subagente-$(date +%Y%m%d)-handback.md"
  [ "$(grep -c '^  escalado_a:' "$artifact")" -eq 1 ]
  [ "$(grep -c '^  motivo:' "$artifact")" -eq 1 ]
}

@test "--max-depth rechaza entradas no decimales y nunca informa PASS" {
  mkdir -p "$TEST_ROOT/agents"
  for value in '' '-1' '0x10' ' 2' '+2' '999999999999999999999999'; do
    run env REPO_ROOT="$REPO_ROOT" AGENTS_DIR="$TEST_ROOT/agents" bash "$DEPTH" --max-depth "$value" --output "$TEST_ROOT/out.md"
    [ "$status" -eq 2 ]
    [[ "$output" != *PASS* ]]
    [ ! -e "$TEST_ROOT/out.md" ]
  done
}

@test "--max-depth decimal válido conserva el uso normal" {
  mkdir -p "$TEST_ROOT/agents"
  printf '%s\n' '---' 'permission.task:' '  allowlist: [child]' '---' > "$TEST_ROOT/agents/parent.md"
  printf '%s\n' '---' 'name: child' '---' > "$TEST_ROOT/agents/child.md"
  run env REPO_ROOT="$REPO_ROOT" AGENTS_DIR="$TEST_ROOT/agents" bash "$DEPTH" --max-depth 2 --output "$TEST_ROOT/out.md"
  [ "$status" -eq 0 ]
  [[ "$output" == *PASS* ]]
  [ -f "$TEST_ROOT/out.md" ]
}
