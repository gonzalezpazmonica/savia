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

@test "dual-estimation: JSON ilegible avisa que no pudo leer la entrada (L10) y no bloquea" {
  run bash -c "printf '%s' 'esto no es json' | bash '$DUAL' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"entrada ilegible"* ]]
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

# --- Revision r1: esquema de Copilot CLI (toolName/toolArgs como cadena JSON) ---

copilot_payload() {
  # $1 = ruta, $2 = clave de contenido, $3 = contenido
  python3 -c '
import json, sys
args = {"path": sys.argv[1], sys.argv[2]: sys.argv[3]}
print(json.dumps({"timestamp": 1, "cwd": "/x", "toolName": "edit", "toolArgs": json.dumps(args)}))
' "$1" "$2" "$3"
}

@test "layer: payload Copilot (toolArgs) fuera de capas Core se permite" {
  P=$(copilot_payload "$PWD/output/a.md" new_str "x")
  run bash -c "printf '%s' '$P' | bash '$LAYER' 2>&1"
  [ "$status" -eq 0 ]
}

@test "layer: payload Copilot (toolArgs) en capa Core con enterprise se bloquea" {
  P=$(copilot_payload "$PWD/.claude/rules/x.md" new_str "ver .claude/enterprise/foo")
  run bash -c "printf '%s' '$P' | bash '$LAYER' 2>&1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"layer contract violation"* ]]
}

@test "layer: payload Copilot con toolArgs sin ruta sigue fallando cerrado" {
  run bash -c "printf '%s' '{\"toolName\":\"edit\",\"toolArgs\":\"{\\\"new_str\\\":\\\"x\\\"}\"}' | bash '$LAYER' 2>&1"
  [ "$status" -eq 2 ]
  [[ "$output" == *"layer contract"* ]]
}

@test "layer: payload Copilot con toolArgs no JSON falla cerrado" {
  run bash -c "printf '%s' '{\"toolName\":\"edit\",\"toolArgs\":\"no-json{\"}' | bash '$LAYER' 2>&1"
  [ "$status" -eq 2 ]
}

@test "plan-gate: sin jq avisa explicitamente y no bloquea" {
  local bindir="$BATS_TEST_TMPDIR/nojq"; mkdir -p "$bindir"
  for t in bash cat timeout dirname python3 env; do ln -sf "$(command -v $t)" "$bindir/$t"; done
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"/x/a.py\"}}' | PATH='$bindir' '$(command -v bash)' '$PLAN' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"jq no disponible"* ]]
}

@test "plan-gate: payload Copilot lee la ruta de toolArgs (no avisa de ruta ilegible)" {
  P=$(copilot_payload "/x/a.md" new_str "x")
  run bash -c "printf '%s' '$P' | bash '$PLAN' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" != *"sin tool_input.file_path legible"* ]]
}

@test "dual-estimation: payload Copilot lee la ruta de toolArgs (no avisa de ruta ausente)" {
  P=$(copilot_payload "/x/a.md" new_str "x")
  run bash -c "printf '%s' '$P' | bash '$DUAL' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" != *"sin file_path en la entrada"* ]]
}

@test "dual-estimation: JSON con espacio tras los dos puntos se lee" {
  printf 'effort: 3 hours\n' > "$BATS_TEST_TMPDIR/s.spec.md"
  run bash -c "printf '%s' '{\"tool_input\": {\"file_path\": \"$BATS_TEST_TMPDIR/s.spec.md\"}}' | bash '$DUAL' 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"falta escala"* ]]
}
