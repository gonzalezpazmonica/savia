#!/usr/bin/env bats
# SE-508 S0 — tests que matan a los mutantes que sobrevivían a la suite base.
# Ref: docs/specs/SE-508-mcp-webfetch-pretooluse-guard.spec.md (Slice S0, AC-6, AC-7)
# Informe: docs/evidence/mutacion/20261129-pr1684.md (auditoría de la PR #1684).
# El script lee transcripts ya escritos; su «registro» es la salida (json o md):
# ahí no debe acabar ni la query, ni el userinfo, ni los parámetros de las tools.

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/se508-observe.py"

setup() {
  T="$(mktemp -d)"
  mkdir -p "$T/tx/proj"
  cat > "$T/catalogo.json" <<'EOF'
{"tools": {
  "mcp__savia-vaults__vault_search": "read_only",
  "mcp__claude_ai_Gmail__send_message": "write",
  "mcp__github__merge_pull_request": "merge"
}}
EOF
  printf '# hosts\ndocs.ejemplo.org\nexample.com\n' > "$T/hosts.txt"
  N=0
}

teardown() {
  [[ -n "${T:-}" && -d "$T" ]] && find "$T" -delete
}

# call <entrypoint> <tool> <input-json> [id]
call() {
  N=$((N + 1))
  local id="${4:-toolu_$N}"
  printf '{"type":"assistant","entrypoint":"%s","timestamp":"2026-11-27T10:%02d:00Z","message":{"content":[{"type":"tool_use","id":"%s","name":"%s","input":%s}]}}\n' \
    "$1" "$N" "$id" "$2" "$3" >> "$T/tx/proj/s.jsonl"
}

# observe [args extra...]
observe() {
  run python3 "$SCRIPT" --catalog "$T/catalogo.json" --hosts "$T/hosts.txt" --format json "$@" "$T/tx"
}

observe_md() {
  run python3 "$SCRIPT" --catalog "$T/catalogo.json" --hosts "$T/hosts.txt" --format md "$T/tx"
}

# campo <n-call> <clave>
campo() {
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["calls"][int(sys.argv[1])][sys.argv[2]])' "$1" "$2"
}

dec() {
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["calls"][int(sys.argv[1])]["decisiones"][sys.argv[2]])' "$1" "$2"
}

ncalls() {
  printf '%s' "$output" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["calls"]))'
}

@test "M04/M07: https://User@example.COM.:443/x pregunta por usuario y el registro solo guarda el host" {
  call cli WebFetch '{"url":"https://User@example.COM.:443/x"}'
  observe
  [ "$status" -eq 0 ]
  [ "$(dec 0 spec)" = "preguntaría" ]
  [ "$(dec 0 sin_persona)" = "rechazaría" ]
  [ "$(campo 0 motivo)" = "usuario en la dirección" ]
  [ "$(campo 0 destino)" = "example.com" ]
  shopt -s nocasematch
  [[ "$output" != *"user@"* ]]
}

@test "M07: la contraseña del userinfo no acaba en el registro" {
  call cli WebFetch '{"url":"https://ana:CLAVE_URL@docs.ejemplo.org/guia"}'
  observe
  [ "$(dec 0 spec)" = "preguntaría" ]
  [[ "$output" != *CLAVE_URL* ]]
  [[ "$output" != *"ana:"* ]]
  observe_md
  [[ "$output" != *CLAVE_URL* ]]
}

@test "M15: URL con ?token=… pregunta, el token no acaba en json ni md y sobra cuenta ? y #" {
  call cli WebFetch '{"url":"https://docs.ejemplo.org/api?token=TOKEN_XYZ#frag"}'
  observe
  [ "$(dec 0 spec)" = "preguntaría" ]
  [ "$(campo 0 motivo)" = "datos en la dirección" ]
  # len("?token=TOKEN_XYZ") + len("#frag") = 16 + 5
  [ "$(campo 0 sobra)" -eq 21 ]
  [[ "$output" != *TOKEN_XYZ* ]]
  observe_md
  [[ "$output" != *TOKEN_XYZ* ]]
}

@test "M05: puerto 443 explícito con https a host permitido pasa" {
  call cli WebFetch '{"url":"https://docs.ejemplo.org:443/guia"}'
  observe
  [ "$(dec 0 spec)" = "pasa" ]
}

@test "M06: host vacío pregunta en todas las políticas que miran hosts y el destino es ?" {
  call cli WebFetch '{"url":"https:///guia"}'
  call cli WebFetch '{"url":"https://:443/guia"}'
  observe
  [ "$status" -eq 0 ]
  for i in 0 1; do
    [ "$(dec $i spec)" = "preguntaría" ]
    [ "$(dec $i sin_persona)" = "rechazaría" ]
    [ "$(dec $i sin_remoto)" = "preguntaría" ]
    [ "$(campo $i destino)" = "?" ]
  done
}

@test "M03: host IDN de la lista casa con su forma punycode en la URL" {
  printf 'bücher.ejemplo\n' > "$T/hosts.txt"
  call cli WebFetch '{"url":"https://xn--bcher-kva.ejemplo/x"}'
  call cli WebFetch '{"url":"https://bücher.ejemplo/x"}'
  observe
  [ "$(dec 0 spec)" = "pasa" ]
  [ "$(dec 1 spec)" = "pasa" ]
  [ "$(campo 1 destino)" = "xn--bcher-kva.ejemplo" ]
}

@test "M01/M02: la lista de hosts se normaliza (mayúsculas y punto final)" {
  printf 'Docs.Ejemplo.ORG.\n' > "$T/hosts.txt"
  call cli WebFetch '{"url":"https://docs.ejemplo.org/guia"}'
  observe
  [ "$(dec 0 spec)" = "pasa" ]
}

@test "M08: los parámetros y el cuerpo de una tool MCP no acaban en el registro" {
  call cli mcp__claude_ai_Gmail__send_message '{"api_key":"CLAVE_MCP","body":"CUERPO_PRIVADO"}'
  call cli mcp__savia-vaults__vault_search '{"query":"CONSULTA_MCP"}'
  call cli WebFetch '{"url":"https://docs.ejemplo.org/guia","prompt":"PROMPT_PRIVADO"}'
  observe
  [ "$status" -eq 0 ]
  for s in CLAVE_MCP CUERPO_PRIVADO CONSULTA_MCP PROMPT_PRIVADO api_key; do
    [[ "$output" != *"$s"* ]]
  done
  observe_md
  for s in CLAVE_MCP CUERPO_PRIVADO CONSULTA_MCP PROMPT_PRIVADO; do
    [[ "$output" != *"$s"* ]]
  done
}

@test "M09: el destino de una tool MCP es su servidor; sin servidor, ?" {
  call cli mcp__savia-vaults__vault_search '{}'
  call cli mcp__solo '{}'
  observe
  [ "$(campo 0 destino)" = "savia-vaults" ]
  [ "$(campo 0 tipo)" = "mcp" ]
  [ "$(campo 1 destino)" = "?" ]
  [ "$(dec 1 spec)" = "preguntaría" ]
}

@test "M10: el resumen cuenta cada política por separado (json y md)" {
  call cli mcp__claude_ai_Gmail__send_message '{}'
  call sdk-cli mcp__claude_ai_Gmail__send_message '{}'
  call cli mcp__savia-vaults__vault_search '{}'
  observe
  r() { printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin)["resumen"]; print(json.dumps(d[sys.argv[1]], sort_keys=True, ensure_ascii=False))' "$1"; }
  [ "$(r spec)" = '{"pasa": 1, "preguntaría": 2}' ]
  [ "$(r sin_persona)" = '{"pasa": 1, "rechazaría": 2}' ]
  [ "$(r sin_remoto)" = '{"preguntaría": 3}' ]
  [ "$(r efectiva)" = '{"pasa": 1, "preguntaría": 1, "rechazaría": 1}' ]
  observe_md
  [[ "$output" == *"| sin_persona | 1 | 0 | 2 | 0 |"* ]]
  [[ "$output" == *"| efectiva | 1 | 1 | 1 | 0 |"* ]]
}

@test "M11: en observación el rc es 0 aunque haya llamadas que se rechazarían (json y md)" {
  call sdk-cli mcp__github__merge_pull_request '{"pull_number":1}'
  call sdk-cli mcp__claude_ai_Gmail__send_message '{}'
  call sdk-cli WebFetch '{"url":"http://atacante.test/"}'
  observe
  [ "$status" -eq 0 ]
  [ "$(dec 0 efectiva)" = "rechazaría" ]
  observe_md
  [ "$status" -eq 0 ]
}

@test "M12: líneas JSON válidas pero con forma basura no tumban el script ni se cuentan" {
  {
    printf '{"tool_use":1,"message":null}\n'
    printf '["tool_use"]\n'
    printf '"tool_use"\n'
    printf '{"message":{"content":"tool_use"}}\n'
    printf '{"message":{"content":[null,"tool_use",{"type":"tool_use"}]}}\n'
  } >> "$T/tx/proj/s.jsonl"
  call cli WebSearch '{"query":"q"}'
  observe
  [ "$status" -eq 0 ]
  [ "$(ncalls)" -eq 1 ]
}

@test "M13: input que no es objeto se trata como vacío: no tumba y WebFetch pregunta sin URL" {
  call cli WebFetch '"basura"'
  call cli WebFetch '["https://docs.ejemplo.org/guia"]'
  call cli WebFetch 'null'
  observe
  [ "$status" -eq 0 ]
  [ "$(ncalls)" -eq 3 ]
  for i in 0 1 2; do
    [ "$(dec $i spec)" = "preguntaría" ]
    [ "$(campo $i motivo)" = "sin URL" ]
  done
}

@test "JSON inválido en stdin: no bloquea y no escribe basura en el registro" {
  call cli WebFetch '{"url":"https://docs.ejemplo.org/guia"}'
  observe
  limpio="$output"
  run bash -c 'printf "{roto BASURA_STDIN" | python3 "$1" --catalog "$2" --hosts "$3" --format json "$4"' _ \
    "$SCRIPT" "$T/catalogo.json" "$T/hosts.txt" "$T/tx"
  [ "$status" -eq 0 ]
  [[ "$output" != *BASURA_STDIN* ]]
  [ "$output" = "$limpio" ]
}

@test "M14: --since incluye las llamadas del mismo día y excluye las anteriores" {
  call cli WebSearch '{"query":"q"}'
  observe --since 2026-11-27
  [ "$(ncalls)" -eq 1 ]
  observe --since 2026-11-28
  [ "$(ncalls)" -eq 0 ]
}
