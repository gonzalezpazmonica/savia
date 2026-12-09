#!/usr/bin/env bats
# L10 (fail-open): la capa de clasificación de .claude/hooks/data-sovereignty-gate.sh
# no puede dejar pasar contenido cuando sovereignty-decide.sh devuelve una salida
# vacía, sin `action` o con una acción desconocida. Solo ALLOW y WARN permiten.
# Ref: revisión Codex de la PR #1772 (P1), lección de seguridad L10.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  P="$(mktemp -d)"
  mkdir -p "$P/scripts" "$P/output"
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf %%s '"'"'{"label":"public","confidence":0.5}'"'"'\n' > "$P/scripts/sovereignty-classify.sh"
  chmod +x "$P/scripts/sovereignty-classify.sh"
  export CLAUDE_PROJECT_DIR="$P"
  export SAVIA_SHIELD_PORT=65535
  export SAVIA_HOOK_PROFILE=security
  unset SAVIA_SHIELD_ENABLED
}
teardown() { rm -rf "$P"; }

# decide <cuerpo del guion>: instala un sovereignty-decide.sh que ejecuta el cuerpo
decide() {
  printf '#!/usr/bin/env bash\n%s\n' "$1" > "$P/scripts/sovereignty-decide.sh"
  chmod +x "$P/scripts/sovereignty-decide.sh"
}

run_hook() {
  local content="texto de prueba suficientemente largo para superar el umbral de cincuenta caracteres del gate"
  local input
  input="$(jq -nc --arg c "$content" '{tool_name:"Write",tool_input:{file_path:"docs/prueba.md",content:$c}}')"
  run bash -c 'printf "%s" "$1" | bash "$2"' _ "$input" "${GATE_HOOK:-$REPO/.claude/hooks/data-sovereignty-gate.sh}"
}

@test "decide con salida vacía: el gate deniega (exit 2)" {
  decide 'exit 0'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decide sin campo action: el gate deniega" {
  decide 'echo "{\"reason\":\"x\"}"'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decide con acción desconocida: el gate deniega" {
  decide 'echo "{\"action\":\"MAYBE\"}"'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decide con JSON inválido: el gate deniega" {
  decide 'echo "no es json"'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decide con action ALLOW: el gate permite" {
  decide 'echo "{\"action\":\"ALLOW\",\"reason\":\"below_threshold\",\"label\":\"public\",\"confidence\":0.5,\"hard_block\":false}"'
  run_hook
  [ "$status" -eq 0 ]
}
@test "decide con action WARN: el gate permite con aviso" {
  decide 'echo "{\"action\":\"WARN\",\"reason\":\"r\",\"label\":\"ambiguous\",\"confidence\":0.5,\"hard_block\":false}"'
  run_hook
  [ "$status" -eq 0 ]
}
@test "decide con action BLOCK: el gate deniega" {
  decide 'echo "{\"action\":\"BLOCK\",\"reason\":\"r\"}"'
  run_hook
  [ "$status" -eq 2 ]
}

# Clasificador (capa 2): si falla, el gate también deniega (revisión Codex F10, P1).
classify() {
  printf '#!/usr/bin/env bash\n%s\n' "$1" > "$P/scripts/sovereignty-classify.sh"
  chmod +x "$P/scripts/sovereignty-classify.sh"
  decide 'echo "{\"action\":\"ALLOW\",\"reason\":\"below_threshold\",\"label\":\"public\",\"confidence\":0.5,\"hard_block\":false}"'
}
@test "clasificador con salida vacía: el gate deniega" {
  classify 'cat >/dev/null; exit 0'
  run_hook
  [ "$status" -eq 2 ]
}
@test "clasificador con salida vacía y exit 1: el gate deniega" {
  classify 'cat >/dev/null; exit 1'
  run_hook
  [ "$status" -eq 2 ]
}
@test "clasificador con JSON inválido: el gate deniega" {
  classify 'cat >/dev/null; echo "no es json"'
  run_hook
  [ "$status" -eq 2 ]
}
@test "clasificador con JSON válido y decisor ALLOW: el gate permite" {
  classify 'cat >/dev/null; echo "{\"label\":\"public\",\"confidence\":0.9}"'
  run_hook
  [ "$status" -eq 0 ]
}

# Herramientas ausentes o que fallan con salida válida (revisión Codex F11, P1).
@test "clasificador ausente: el gate deniega" {
  decide 'echo "{\"action\":\"ALLOW\",\"reason\":\"below_threshold\",\"label\":\"public\",\"confidence\":0.5,\"hard_block\":false}"'
  rm -f "$P/scripts/sovereignty-classify.sh"
  run_hook
  [ "$status" -eq 2 ]
}
@test "clasificador no ejecutable: el gate deniega" {
  decide 'echo "{\"action\":\"ALLOW\",\"reason\":\"below_threshold\",\"label\":\"public\",\"confidence\":0.5,\"hard_block\":false}"'
  chmod -x "$P/scripts/sovereignty-classify.sh"
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor ausente: el gate deniega" {
  rm -f "$P/scripts/sovereignty-decide.sh"
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor no ejecutable: el gate deniega" {
  decide 'echo "{\"action\":\"ALLOW\",\"reason\":\"below_threshold\",\"label\":\"public\",\"confidence\":0.5,\"hard_block\":false}"'
  chmod -x "$P/scripts/sovereignty-decide.sh"
  run_hook
  [ "$status" -eq 2 ]
}
@test "clasificador con JSON válido pero exit 1: el gate deniega" {
  classify 'cat >/dev/null; echo "{\"label\":\"public\",\"confidence\":0.9}"; exit 1'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor con ALLOW válido pero exit 1: el gate deniega" {
  decide 'echo "{\"action\":\"ALLOW\",\"reason\":\"below_threshold\",\"label\":\"public\",\"confidence\":0.5,\"hard_block\":false}"; exit 1'
  run_hook
  [ "$status" -eq 2 ]
}
@test "contenido corto sin herramientas: el gate sigue permitiendo" {
  rm -f "$P/scripts/sovereignty-classify.sh"
  local input
  input="$(jq -nc '{tool_name:"Write",tool_input:{file_path:"docs/p.md",content:"corto"}}')"
  run bash -c 'printf "%s" "$1" | bash "$2"' _ "$input" "$REPO/.claude/hooks/data-sovereignty-gate.sh"
  [ "$status" -eq 0 ]
}

# ── Auditoría externa de Codex (2026-12-09), P1: esquema completo del decisor ─────────
# ALLOW sin validar el esquema entero dejaba pasar {"action":"ALLOW"} y respuestas con
# campos de más. Esquema exigido: exactamente action, reason, label, confidence, hard_block.
decide_json() { decide "printf '%s\\n' '$1'"; }
@test "decisor: ALLOW incompleto (solo action) se deniega" {
  decide_json '{"action":"ALLOW"}'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor: ALLOW sin hard_block se deniega" {
  decide_json '{"action":"ALLOW","reason":"r","label":"public","confidence":0.5}'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor: ALLOW completo con campo de más se deniega" {
  decide_json '{"action":"ALLOW","reason":"r","label":"public","confidence":0.5,"hard_block":false,"extra":1}'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor: ALLOW con tipos erróneos se deniega" {
  decide_json '{"action":"ALLOW","reason":1,"label":"public","confidence":"0.5","hard_block":"no"}'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor: ALLOW con etiqueta fuera de la lista se deniega" {
  decide_json '{"action":"ALLOW","reason":"r","label":"x","confidence":0.5,"hard_block":false}'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor: ALLOW con confianza fuera de [0,1] se deniega" {
  decide_json '{"action":"ALLOW","reason":"r","label":"public","confidence":7,"hard_block":false}'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor: ALLOW con hard_block true se deniega" {
  decide_json '{"action":"ALLOW","reason":"r","label":"public","confidence":0.5,"hard_block":true}'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor: WARN incompleto se deniega" {
  decide_json '{"action":"WARN","reason":"r"}'
  run_hook
  [ "$status" -eq 2 ]
}
@test "decisor: respuesta completa y válida con ALLOW permite" {
  decide_json '{"action":"ALLOW","reason":"below_threshold","label":"public","confidence":0.5,"hard_block":false}'
  run_hook
  [ "$status" -eq 0 ]
}
@test "decisor: respuesta completa y válida con WARN permite" {
  decide_json '{"action":"WARN","reason":"ambiguous","label":"ambiguous","confidence":0.5,"hard_block":false}'
  run_hook
  [ "$status" -eq 0 ]
}
