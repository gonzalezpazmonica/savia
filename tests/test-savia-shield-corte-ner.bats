#!/usr/bin/env bats
# test-savia-shield-corte-ner.bats — auditoría Shield 2026-12-23, dos P1.
# gate() recortaba el contenido a 20 000 caracteres y el daemon NER daba CLEAN
# cuando el análisis fallaba. No arranca servicios ni usa red: los módulos se
# cargan en el proceso de test y curl se sustituye por un doble.
# Ref: docs/rules/domain/data-sovereignty.md
# Target: scripts/shield-ner-hook.sh, scripts/savia-shield-daemon.py,
#         scripts/shield-ner-daemon.py

teardown() {
  rm -rf "$WORK"
}

setup() {
  REPO="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  HOOK="$REPO/scripts/shield-ner-hook.sh"
  grep -q 'set -uo pipefail' "$HOOK"
  WORK="$(mktemp -d "${BATS_TEST_TMPDIR}/w.XXXXXX")"
  export HOME="$WORK/home"
  mkdir -p "$HOME" "$WORK/bin" "$WORK/proj/docs"
  export CLAUDE_PROJECT_DIR="$WORK/proj"
  # curl doble: /health responde; /scan devuelve lo que diga FAKE_SCAN.
  cat > "$WORK/bin/curl" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  */health*) echo '{"status":"ok"}' ;;
  *) case "$*" in *@-*) cat >/dev/null ;; esac
     printf '%s' "${FAKE_SCAN:-}" ;;
esac
EOF
  chmod +x "$WORK/bin/curl"
}

py() {
  python3 -B "$REPO/tests/python/shield_corte_ner_cases.py" "$@"
}

run_hook() {
  local input
  input='{"tool_input":{"file_path":"docs/nota.md","content":"Zyxal Quorvane firma el acta de hoy"}}'
  run env PATH="$WORK/bin:$PATH" FAKE_SCAN="$1" bash "$HOOK" <<<"$input"
}

# ── Gate: el contenido se escanea entero ─────────────────────────────────────

@test "gate bloquea una credencial situada detrás de los 20 000 caracteres" {
  py gate_tail_credential
}

@test "gate bloquea una entidad NER situada detrás de los 20 000 caracteres" {
  py gate_tail_entity
}

@test "gate bloquea una entidad NER justo en la frontera entre trozos" {
  py gate_boundary_entity
}

@test "scan mira los bloques base64 posteriores al vigésimo" {
  py b64_after_twentieth
}

@test "scan decodifica una credencial que cruza los 200 caracteres de base64" {
  py b64_across_slice
}

@test "large: 1 MB hostil a las expresiones regulares termina en segundos" {
  py redos_one_megabyte
}

@test "gate conserva la detección de cadena de conexión y clave privada" {
  py connection_and_key_still_block
}

@test "un BLOCK ya encontrado se entrega aunque el NER agote su presupuesto" {
  py budget_returns_existing_block
}

# ── Daemon NER: un análisis fallido nunca es CLEAN ───────────────────────────

@test "NER error: fallan los dos idiomas y el resultado no es CLEAN" {
  py ner_both_fail
}

@test "NER error: falla un idioma sin hallazgos y el resultado no es CLEAN" {
  py ner_one_fails
}

@test "NER: falla un idioma y el otro detecta: sigue siendo PII_DETECTED" {
  py ner_one_fails_with_pii
}

@test "NER: los dos idiomas sin hallazgos siguen dando CLEAN" {
  py ner_clean
}

@test "NER: carga el modelo inglés cuando está instalado" {
  py ner_loads_english
}

# ── Casos borde ──────────────────────────────────────────────────────────────

@test "empty: contenido vacío o de menos de 10 caracteres sigue siendo ALLOW" {
  py edge_empty_and_tiny
}

@test "boundary: longitud exacta del trozo y un carácter más" {
  py edge_chunk_limit
}

@test "empty: hook NER sin entrada no hace nada" {
  run env PATH="$WORK/bin:$PATH" bash "$HOOK" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ── Consumidor del daemon NER ────────────────────────────────────────────────

@test "hook NER: estado UNKNOWN bloquea, no se trata como limpio" {
  run_hook '{"verdict":"UNKNOWN","entities":[],"errors":["es","en"]}'
  [ "$status" -eq 2 ]
  [[ "$output" == *"UNKNOWN"* ]]
}

@test "hook NER: respuesta sin veredicto bloquea" {
  run_hook '{"error":"boom"}'
  [ "$status" -eq 2 ]
}

@test "hook NER: respuesta ilegible bloquea" {
  run_hook 'esto no es json'
  [ "$status" -eq 2 ]
}

@test "hook NER: CLEAN sigue pasando y PII_DETECTED sigue bloqueando" {
  run_hook '{"verdict":"CLEAN","entities":[]}'
  [ "$status" -eq 0 ]
  run_hook '{"verdict":"PII_DETECTED","entities":[]}'
  [ "$status" -eq 2 ]
}

# ── Daemon unificado (el registrado): revisión r1 ────────────────────────────

# data-sovereignty-gate.sh real; curl doble que devuelve el JSON de gate().
run_gate_hook() {
  local dest="$1" verdict_json="$2" input
  input="$(jq -nc --arg p "$dest" \
    '{tool_name:"Write",tool_input:{file_path:$p,content:"nota breve"}}')"
  mkdir -p "$(dirname "$dest")"
  run env SAVIA_TRUSTED_BIN_DIRS="$WORK/bin:/usr/bin:/bin" FAKE_SCAN="$verdict_json" \
    SAVIA_WORKSPACE_DIR="$WORK/proj" SAVIA_HOOK_PROFILE=security SAVIA_SHIELD_ENABLED=true \
    bash "$REPO/.claude/hooks/data-sovereignty-gate.sh" <<<"$input"
}

@test "scan del daemon unificado: NER fallido es UNKNOWN, no CLEAN" {
  py main_scan_ner_fails
}

@test "gate bloquea cuando el NER falla en uno o en los dos idiomas" {
  py main_gate_ner_fails
}

@test "NER error: el log no arrastra el texto analizado" {
  py main_ner_error_hides_text
}

@test "shield-ner-hook bloquea la respuesta real de /scan con el NER fallido" {
  run_hook "$(py emit scan fail)"
  [ "$status" -eq 2 ]
  [[ "$output" == *"UNKNOWN"* ]]
}

@test "gate hook: destino N3 con NER completo sigue permitiendo nombres" {
  run_gate_hook "$WORK/proj/vaults/nota.md" "$(py emit gate ok)"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nombres propios permitidos"* ]]
}

@test "gate hook: destino N3 no rebaja un análisis cortado por presupuesto" {
  run_gate_hook "$WORK/proj/vaults/nota.md" "$(py emit gate budget)"
  [ "$status" -eq 2 ]
  [[ "$output" == *"NER_INCOMPLETE"* ]]
}

@test "gate hook: SH01 no rebaja un análisis cortado por presupuesto" {
  local json
  # Las entidades vistas son código: solo la marca de análisis incompleto lo frena.
  json="$(py emit gate budget | jq -c '.entities |= map(if .type == "PERSON" then .text = "timeout=30" else . end)')"
  run_gate_hook "$WORK/proj/scripts/util.py" "$json"
  [ "$status" -eq 2 ]
  [[ "$output" == *"NER_INCOMPLETE"* ]]
}

@test "gate: el cruce con un fichero existente lee más allá de 10 000 caracteres" {
  py crosswrite_past_ten_thousand
}

# ── Camino real hook -> curl -> /gate con contenido grande: revisión r2 ──────

# curl doble: apunta cada llamada a /gate con los bytes del cuerpo recibido (como
# argumento o por la entrada estándar) y bloquea solo si el nombre viene dentro.
gate_curl_double() {
  cat > "$WORK/bin/curl" <<'EOF'
#!/usr/bin/env bash
url="" body=""
while (( $# )); do
  case "$1" in
    -d|--data|--data-binary) body="$2"; shift ;;
    http://*) url="$1" ;;
  esac
  shift
done
case "$url" in
  */health) echo '{"status":"ok"}' ;;
  */gate)
    out="${0%/*}/../gate.body"
    if [[ "$body" == "@-" ]]; then cat > "$out"; else printf '%s' "$body" > "$out"; fi
    wc -c < "$out" >> "${0%/*}/../gate.log"
    if grep -q 'Zyxal Quorvane' "$out"; then
      echo '{"verdict":"BLOCK","entities":[{"type":"PERSON","text":"Zyxal Quorvane"}]}'
    else
      echo '{"verdict":"ALLOW","entities":[]}'
    fi ;;
esac
EOF
  chmod +x "$WORK/bin/curl"
  # Clasificador y decisor dobles sin hallazgos: el respaldo no tiene NER y no
  # debe tocar Ollama desde un test.
  mkdir -p "$WORK/proj/scripts"
  cat > "$WORK/proj/scripts/sovereignty-classify.sh" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
echo '{"label":"public","confidence":0.9}'
EOF
  cat > "$WORK/proj/scripts/sovereignty-decide.sh" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
echo '{"action":"ALLOW","reason":"stub","label":"public","confidence":0.9,"hard_block":false}'
EOF
  chmod +x "$WORK/proj/scripts/"sovereignty-*.sh
}

# $1: repeticiones de relleno (8 bytes cada una); $2: cola del contenido.
run_gate_hook_big() {
  awk -v n="$1" -v tail="$2" 'BEGIN { for (i = 0; i < n; i++) printf "palabra "; printf "%s", tail }' \
    > "$WORK/content"
  jq -nc --arg p "$WORK/proj/docs/n.md" --rawfile c "$WORK/content" \
    '{tool_name:"Write",tool_input:{file_path:$p,content:$c}}' | tr -d '\n' > "$WORK/input.json"
  run env SAVIA_TRUSTED_BIN_DIRS="$WORK/bin:/usr/bin:/bin" \
    SAVIA_WORKSPACE_DIR="$WORK/proj" SAVIA_HOOK_PROFILE=security SAVIA_SHIELD_ENABLED=true \
    bash "$REPO/.claude/hooks/data-sovereignty-gate.sh" < "$WORK/input.json"
}

@test "gate hook: más de 131072 bytes llegan enteros a /gate y el nombre del final bloquea" {
  gate_curl_double
  run_gate_hook_big 17000 "Zyxal Quorvane firma."
  [ "$(wc -c < "$WORK/input.json")" -gt 131072 ]
  [ -f "$WORK/gate.log" ]
  [ "$(cat "$WORK/gate.log")" -eq "$(wc -c < "$WORK/input.json")" ]
  [ "$status" -eq 2 ]
  [[ "$output" == *"PII detectado"* ]]
}

@test "gate hook: contenido grande sin hallazgos se sigue permitiendo" {
  gate_curl_double
  run_gate_hook_big 17000 "fin del acta."
  [ -f "$WORK/gate.log" ]
  [ "$status" -eq 0 ]
}
