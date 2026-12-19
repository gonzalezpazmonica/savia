#!/usr/bin/env bats
# Revisión Codex de la PR #1772 (P1, fusion17): decisión de soberanía que
# permite por defecto cuando falta información. `{}` o una etiqueta ausente,
# desconocida o de tipo incorrecto no pueden acabar en ALLOW: el esquema de la
# salida del clasificador se valida y, si no es válido, se falla cerrado.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  DECIDE="$REPO/scripts/sovereignty-decide.sh"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$CLAUDE_PROJECT_DIR/config" "$CLAUDE_PROJECT_DIR/scripts" "$CLAUDE_PROJECT_DIR/output"
  cp "$REPO/config/sovereignty-thresholds.yaml" "$CLAUDE_PROJECT_DIR/config/"
  export SAVIA_SHIELD_PORT=65535
  export SAVIA_HOOK_PROFILE=security
  unset SAVIA_SHIELD_ENABLED
}

# decide_in <json> <dest>
decide_in() { run bash "$DECIDE" --dest "$2" <<<"$1"; }

assert_blocked() {
  [ "$status" -eq 1 ]
  [ "$(jq -r .action <<<"$output")" = BLOCK ]
}

@test "decide n1/n4: {} falla cerrado" {
  for d in n1 n4; do
    decide_in '{}' "$d"; assert_blocked
  done
}

@test "decide n1/n4: etiqueta desconocida falla cerrado" {
  for d in n1 n4; do
    decide_in '{"label":"internal","confidence":0.1}' "$d"; assert_blocked
  done
}

@test "decide n1/n4: etiqueta ausente falla cerrado" {
  for d in n1 n4; do
    decide_in '{"confidence":0.1,"deterministic_matches":[]}' "$d"; assert_blocked
  done
}

@test "decide n1/n4: etiqueta de tipo incorrecto falla cerrado" {
  for d in n1 n4; do
    decide_in '{"label":1,"confidence":0.1}' "$d"; assert_blocked
    decide_in '{"label":["public"],"confidence":0.1}' "$d"; assert_blocked
    decide_in '{"label":null,"confidence":0.1}' "$d"; assert_blocked
  done
}

@test "decide n1/n4: confianza ausente, de tipo incorrecto o fuera de rango falla cerrado" {
  for d in n1 n4; do
    decide_in '{"label":"public"}' "$d"; assert_blocked
    decide_in '{"label":"public","confidence":"0.1"}' "$d"; assert_blocked
    decide_in '{"label":"public","confidence":7}' "$d"; assert_blocked
    decide_in '{"label":"public","confidence":-1}' "$d"; assert_blocked
  done
}

@test "decide n1/n4: deterministic_matches de tipo incorrecto falla cerrado" {
  for d in n1 n4; do
    decide_in '{"label":"public","confidence":0.1,"deterministic_matches":"aws_key"}' "$d"; assert_blocked
    decide_in '{"label":"public","confidence":0.1,"deterministic_matches":[1]}' "$d"; assert_blocked
  done
}

@test "decide n1/n4: entrada que no es un objeto falla cerrado" {
  for d in n1 n4; do
    decide_in '[]' "$d"; assert_blocked
    decide_in '"public"' "$d"; assert_blocked
    decide_in 'no es json' "$d"; assert_blocked
  done
}

@test "decide n1/n4: JSON válido con campos extra pero sin etiqueta válida falla cerrado" {
  for d in n1 n4; do
    decide_in '{"foo":1,"action":"ALLOW"}' "$d"; assert_blocked
  done
}

@test "decide: etiqueta válida con campos extra sigue pasando y los extras no pisan la decisión" {
  decide_in '{"schema":"savia.classify/2.0","label":"public","confidence":0.65,"deterministic_matches":[],"extra":{"action":"BLOCK"},"action":"BLOCK"}' n1
  [ "$status" -eq 0 ]
  [ "$(jq -r .action <<<"$output")" = ALLOW ]
}

@test "decide: etiqueta public válida permite en n1 y n4" {
  decide_in '{"label":"public","confidence":0.97}' n1
  [ "$status" -eq 0 ]; [ "$(jq -r .action <<<"$output")" = ALLOW ]
  decide_in '{"label":"public","confidence":0.97,"deterministic_matches":[]}' n4
  [ "$status" -eq 0 ]; [ "$(jq -r .action <<<"$output")" = ALLOW ]
}

@test "decide: ambiguous y confidential válidos conservan su decisión" {
  decide_in '{"label":"ambiguous","confidence":0.5}' n1
  [ "$(jq -r .action <<<"$output")" = WARN ]
  decide_in '{"label":"confidential","confidence":0.95}' n1
  [ "$status" -eq 1 ]; [ "$(jq -r .reason <<<"$output")" = confidential_high_confidence ]
}

@test "decide: ambiguous_action de la política fuera de lista falla cerrado" {
  sed -i 's/ambiguous_action: WARN/ambiguous_action: MAYBE/' "$CLAUDE_PROJECT_DIR/config/sovereignty-thresholds.yaml"
  decide_in '{"label":"ambiguous","confidence":0.5}' n1; assert_blocked
}

# ── Gate: la salida del clasificador sin esquema válido deniega ──────────────
gate_with_classifier() {
  # $1: salida cruda del clasificador; el decisor real es el del repo.
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf %%s %q\n' "$1" > "$CLAUDE_PROJECT_DIR/scripts/sovereignty-classify.sh"
  cp "$DECIDE" "$CLAUDE_PROJECT_DIR/scripts/sovereignty-decide.sh"
  chmod +x "$CLAUDE_PROJECT_DIR/scripts/"*.sh
  local content="texto de prueba suficientemente largo para superar el umbral de cincuenta caracteres del gate"
  local input
  input="$(jq -nc --arg c "$content" '{tool_name:"Write",tool_input:{file_path:"docs/prueba.md",content:$c}}')"
  run bash -c 'printf "%s" "$1" | bash "$2"' _ "$input" "$REPO/.claude/hooks/data-sovereignty-gate.sh"
}

@test "gate: clasificador que devuelve {} deniega" {
  gate_with_classifier '{}'; [ "$status" -eq 2 ]
}
@test "gate: etiqueta desconocida deniega" {
  gate_with_classifier '{"label":"internal","confidence":0.2}'; [ "$status" -eq 2 ]
}
@test "gate: etiqueta ausente deniega" {
  gate_with_classifier '{"confidence":0.2}'; [ "$status" -eq 2 ]
}
@test "gate: etiqueta de tipo incorrecto deniega" {
  gate_with_classifier '{"label":5,"confidence":0.2}'; [ "$status" -eq 2 ]
}
@test "gate: JSON válido con campos extra pero sin etiqueta válida deniega" {
  gate_with_classifier '{"foo":"bar","action":"ALLOW"}'; [ "$status" -eq 2 ]
}
@test "gate: etiqueta public válida con campos extra sigue pasando" {
  gate_with_classifier '{"schema":"savia.classify/2.0","label":"public","confidence":0.65,"deterministic_matches":[],"model":"x"}'
  [ "$status" -eq 0 ]
}
