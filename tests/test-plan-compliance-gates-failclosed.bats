#!/usr/bin/env bats
# AUD14 plan-compliance-gates: fail-closed layer contract y avisos explicitos
# en los hooks warning-only (plan-gate, dual-estimation-gate).

LAYER=".claude/hooks/validate-layer-contract.sh"
PLAN=".claude/hooks/plan-gate.sh"
DUAL=".claude/hooks/dual-estimation-gate.sh"

setup() {
  export SAVIA_HOOK_PROFILE="standard"
  export CLAUDE_PROJECT_DIR="$(pwd)"
}

@test "layer: tool_input sin file_path falla cerrado con diagnostico" {
  run bash -c "printf '%s' '{\"tool_input\":{}}' | bash '$LAYER' 2>&1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"layer contract"* ]]
}

@test "layer: JSON invalido falla cerrado con diagnostico" {
  run bash -c "printf '%s' 'no-json{' | bash '$LAYER' 2>&1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"layer contract"* ]]
}

@test "layer: stdin vacio falla cerrado con diagnostico" {
  run bash -c "bash '$LAYER' < /dev/null 2>&1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"layer contract"* ]]
}

@test "layer: directorio de proyecto inexistente falla cerrado" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"CLAUDE.md\",\"content\":\"x\"}}' | CLAUDE_PROJECT_DIR=/nonexistent-aud14 bash '$LAYER' 2>&1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"layer contract"* ]]
}

@test "layer: edicion valida fuera de capas Core sigue permitida" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"$PWD/output/a.md\",\"content\":\"x\"}}' | bash '$LAYER'"
  [ "$status" -eq 0 ]
}

@test "layer: borrado (contenido vacio) con file_path valido se permite" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"$PWD/.claude/rules/x.md\",\"new_string\":\"\"}}' | bash '$LAYER'"
  [ "$status" -eq 0 ]
}

@test "plan-gate: sin file_path avisa explicitamente y no bloquea" {
  run bash -c "printf '%s' '{\"tool_input\":{}}' | bash '$PLAN' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Plan Gate"* ]]
}

@test "plan-gate: sin directorio projects avisa y no bloquea" {
  local d="$BATS_TEST_TMPDIR/noproj"; mkdir -p "$d"
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"/x/a.py\"}}' | CLAUDE_PROJECT_DIR='$d' bash '$PLAN' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Plan Gate"* ]]
}

@test "dual-estimation: sin file_path avisa explicitamente y no bloquea" {
  run bash -c "printf '%s' '{\"tool_input\":{}}' | bash '$DUAL' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Dual Estimation"* ]]
}

@test "dual-estimation: spec inexistente avisa y no bloquea" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"/nonexistent/a.spec.md\"}}' | bash '$DUAL' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Dual Estimation"* ]]
}

@test "dual-estimation: spec vacia avisa y no bloquea" {
  : > "$BATS_TEST_TMPDIR/e.spec.md"
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"$BATS_TEST_TMPDIR/e.spec.md\"}}' | bash '$DUAL' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Dual Estimation"* ]]
}
