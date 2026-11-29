#!/usr/bin/env bats
# SE-508 S0 — medida en modo observación sobre llamadas reales.
# Ref: docs/specs/SE-508-mcp-webfetch-pretooluse-guard.spec.md (Slice S0, AC-6, AC-7, AC-11)
# El script lee transcripts de Claude Code ya escritos, no decide nada en vivo
# y no registra ningún hook: solo cuenta qué habría hecho cada política.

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
  printf '# hosts\ndocs.ejemplo.org\n' > "$T/hosts.txt"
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

observe() {
  run python3 "$SCRIPT" --catalog "$T/catalogo.json" --hosts "$T/hosts.txt" --format json "$T/tx"
}

# dec <n-call> <policy>
dec() {
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["calls"][int(sys.argv[1])]["decisiones"][sys.argv[2]])' "$1" "$2"
}

@test "existe y es ejecutable con python3" {
  [[ -f "$SCRIPT" ]]
  run python3 "$SCRIPT" --help
  [ "$status" -eq 0 ]
}

@test "MCP read_only del catálogo pasa con la política de la spec" {
  call cli mcp__savia-vaults__vault_search '{"query":"x"}'
  observe
  [ "$status" -eq 0 ]
  [ "$(dec 0 spec)" = "pasa" ]
}

@test "negativo: MCP write pregunta con persona y se rechaza sin persona" {
  call cli mcp__claude_ai_Gmail__send_message '{"to":["a@b.test"]}'
  observe
  [ "$(dec 0 spec)" = "preguntaría" ]
  [ "$(dec 0 sin_persona)" = "rechazaría" ]
}

@test "negativo: merge por MCP se rechaza en todas las políticas" {
  call cli mcp__github__merge_pull_request '{"pull_number":1}'
  observe
  for p in spec sin_persona webfetch_siempre_pregunta sin_remoto; do
    [ "$(dec 0 $p)" = "rechazaría" ]
  done
}

@test "negativo: tool MCP fuera del catálogo pregunta, nunca pasa" {
  call cli mcp__claude_ai_Miro__board_create '{}'
  observe
  [ "$(dec 0 spec)" = "preguntaría" ]
  [ "$(dec 0 sin_persona)" = "rechazaría" ]
}

@test "WebFetch a host permitido sin query pasa; con query pregunta y no filtra el valor" {
  call cli WebFetch '{"url":"https://docs.ejemplo.org/guia","prompt":"p"}'
  call cli WebFetch '{"url":"https://docs.ejemplo.org/api?token=SECRETO123","prompt":"p"}'
  observe
  [ "$(dec 0 spec)" = "pasa" ]
  [ "$(dec 1 spec)" = "preguntaría" ]
  [[ "$output" != *SECRETO123* ]]
}

@test "límite: path de 200 pasa, 201 pregunta, segmento de 65 pregunta" {
  p200="/$(printf 'a%.0s' $(seq 1 63))/$(printf 'b%.0s' $(seq 1 63))/$(printf 'c%.0s' $(seq 1 63))/$(printf 'd%.0s' $(seq 1 7))"
  p201="${p200}e"
  s65="/$(printf 'x%.0s' $(seq 1 65))"
  [ "${#p200}" -eq 200 ]
  call cli WebFetch "{\"url\":\"https://docs.ejemplo.org${p200}\"}"
  call cli WebFetch "{\"url\":\"https://docs.ejemplo.org${p201}\"}"
  call cli WebFetch "{\"url\":\"https://docs.ejemplo.org${s65}\"}"
  observe
  [ "$(dec 0 spec)" = "pasa" ]
  [ "$(dec 1 spec)" = "preguntaría" ]
  [ "$(dec 2 spec)" = "preguntaría" ]
}

@test "límite de host: imitaciones, userinfo, puerto y http preguntan; mayúsculas y punto final pasan" {
  call cli WebFetch '{"url":"https://docs.ejemplo.org.atacante.net/"}'
  call cli WebFetch '{"url":"https://atacante.net/docs.ejemplo.org"}'
  call cli WebFetch '{"url":"https://docs.ejemplo.org@atacante.test/"}'
  call cli WebFetch '{"url":"https://docs.ejemplo.org:8443/"}'
  call cli WebFetch '{"url":"http://docs.ejemplo.org/"}'
  call cli WebFetch '{"url":"https://DOCS.Ejemplo.org./guia"}'
  observe
  for i in 0 1 2 3 4; do
    [ "$(dec $i spec)" = "preguntaría" ]
  done
  [ "$(dec 5 spec)" = "pasa" ]
}

@test "fail-closed: WebFetch sin URL pregunta" {
  call cli WebFetch '{"prompt":"p"}'
  observe
  [ "$(dec 0 spec)" = "preguntaría" ]
}

@test "WebSearch solo se registra, también sin persona, y no guarda la query" {
  call sdk-cli WebSearch '{"query":"CONSULTA_PRIVADA"}'
  observe
  [ "$(dec 0 spec)" = "solo se registra" ]
  [ "$(dec 0 sin_persona)" = "solo se registra" ]
  [[ "$output" != *CONSULTA_PRIVADA* ]]
}

@test "negativo: si la premisa de redirecciones falla, todo WebFetch pregunta" {
  call cli WebFetch '{"url":"https://docs.ejemplo.org/guia"}'
  observe
  [ "$(dec 0 webfetch_siempre_pregunta)" = "preguntaría" ]
}

@test "negativo: sin remoto legible, read_only y hosts permitidos preguntan" {
  call cli mcp__savia-vaults__vault_search '{}'
  call cli WebFetch '{"url":"https://docs.ejemplo.org/guia"}'
  observe
  [ "$(dec 0 sin_remoto)" = "preguntaría" ]
  [ "$(dec 1 sin_remoto)" = "preguntaría" ]
}

@test "la decisión efectiva usa sin_persona para claude -p y spec para la sesión interactiva" {
  call cli mcp__claude_ai_Gmail__send_message '{}'
  call sdk-cli mcp__claude_ai_Gmail__send_message '{}'
  observe
  [ "$(dec 0 efectiva)" = "preguntaría" ]
  [ "$(dec 1 efectiva)" = "rechazaría" ]
}

@test "una misma llamada repetida en el transcript se cuenta una vez" {
  call cli WebFetch '{"url":"https://docs.ejemplo.org/guia"}' toolu_dup
  call cli WebFetch '{"url":"https://docs.ejemplo.org/guia"}' toolu_dup
  observe
  n=$(printf '%s' "$output" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["calls"]))')
  [ "$n" -eq 1 ]
}

@test "ignora líneas corruptas y otras tools" {
  printf 'no es json\n' >> "$T/tx/proj/s.jsonl"
  call cli Bash '{"command":"ls"}'
  call cli WebSearch '{"query":"q"}'
  observe
  [ "$status" -eq 0 ]
  n=$(printf '%s' "$output" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["calls"]))')
  [ "$n" -eq 1 ]
}

@test "resumen en markdown con conteo por política" {
  call cli mcp__claude_ai_Gmail__send_message '{}'
  call cli WebFetch '{"url":"https://docs.ejemplo.org/guia"}'
  run python3 "$SCRIPT" --catalog "$T/catalogo.json" --hosts "$T/hosts.txt" --format md "$T/tx"
  [ "$status" -eq 0 ]
  [[ "$output" == *"| spec |"* ]]
  [[ "$output" == *"preguntaría"* ]]
}

@test "negativo: catálogo ausente o ilegible termina con error, no con todo pasa" {
  call cli mcp__savia-vaults__vault_search '{}'
  run python3 "$SCRIPT" --catalog "$T/no-existe.json" --hosts "$T/hosts.txt" --format json "$T/tx"
  [ "$status" -eq 2 ]
  printf '{roto' > "$T/roto.json"
  run python3 "$SCRIPT" --catalog "$T/roto.json" --hosts "$T/hosts.txt" --format json "$T/tx"
  [ "$status" -eq 2 ]
}
