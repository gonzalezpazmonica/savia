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

@test "mask no declara seguro un texto que el NER no analizó" {
  py main_mask_ner_incomplete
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

# ── Respaldo sin daemon: el acierto no se pierde en contenidos grandes (r1 P1) ─
# `echo … | grep -q` con pipefail: grep salía al primer acierto, echo recibía
# SIGPIPE y la tubería daba falso. La credencial va en el carácter 30 000 (el
# clasificador solo lee 20 000) y detrás quedan más de 200 000.

filler() { awk -v n="$1" 'BEGIN { for (i = 0; i < n; i++) print "palabra palabra palabra" }'; }

# curl doble sin daemon, y clasificador y decisor sin hallazgos.
no_daemon_doubles() {
  gate_curl_double
  printf '#!/usr/bin/env bash\nexit 7\n' > "$WORK/bin/curl"
}

# Fichero $WORK/content -> hook real sobre docs/n.md.
run_gate_fallback() {
  jq -nc --arg p "$WORK/proj/docs/n.md" --rawfile c "$WORK/content" \
    '{tool_name:"Write",tool_input:{file_path:$p,content:$c}}' > "$WORK/input.json"
  run env SAVIA_TRUSTED_BIN_DIRS="${TRUSTED:-$WORK/bin:/usr/bin:/bin}" \
    SAVIA_WORKSPACE_DIR="$WORK/proj" SAVIA_HOOK_PROFILE=security SAVIA_SHIELD_ENABLED=true \
    bash "$REPO/.claude/hooks/data-sovereignty-gate.sh" < "$WORK/input.json"
}

# $1: línea con la credencial; $2: razón esperada del bloqueo.
assert_buried_blocks() {
  { filler 1250; printf '%s\n' "$1"; filler 9000; } > "$WORK/content"
  [ "$(wc -c < "$WORK/content")" -gt 200000 ]
  run_gate_fallback
  echo "$2: status=$status $output"
  [ "$status" -eq 2 ]
  [[ "$output" == *"$2"* ]]
}

@test "respaldo grande: una clave AWS en el carácter 30000 bloquea" {
  no_daemon_doubles
  assert_buried_blocks "AK""IA0000000000000000" "aws_key"
}

@test "respaldo grande: una cadena de conexión en el carácter 30000 bloquea" {
  no_daemon_doubles
  assert_buried_blocks "jd""bc:postgresql://h/db" "connection_string"
  assert_buried_blocks "Ser""ver=h;Pass""word=x" "connection_string"
}

@test "respaldo grande: token, clave privada, SAS e IP interna bloquean" {
  no_daemon_doubles
  assert_buried_blocks "gh""p_000000000000000000000000000000000000" "github_token"
  assert_buried_blocks "s""k-00000000000000000000000000000000" "openai_key"
  assert_buried_blocks "s""v=2024-01-01" "azure_sas"
  assert_buried_blocks "-----BEG""IN RSA PRIV""ATE KEY-----" "private_key"
  assert_buried_blocks "192.""168.1.10" "internal_ip"
}

@test "respaldo grande: una cadena partida entre fichero y escritura bloquea" {
  no_daemon_doubles
  printf 'Ser''ver=h;' > "$WORK/proj/docs/n.md"
  { printf 'Pass''word=x\n'; filler 9000; } > "$WORK/content"
  run_gate_fallback
  [ "$status" -eq 2 ]
  [[ "$output" == *"split_write"* ]]
}

@test "respaldo grande sin python3: la credencial dentro de un base64 largo bloquea" {
  no_daemon_doubles
  mkdir -p "$WORK/nopy"
  local t
  for t in bash cat timeout jq dirname mkdir grep sort base64 date mktemp rm head tr realpath git env sed; do
    ln -s "$(command -v "$t")" "$WORK/nopy/$t"
  done
  ln -s "$WORK/bin/curl" "$WORK/nopy/curl"
  { printf 'AK''IA0000000000000000\n'; filler 9000; } | base64 -w0 > "$WORK/content"
  TRUSTED="$WORK/nopy" run_gate_fallback
  [ "$status" -eq 2 ]
  [[ "$output" == *"base64_credential"* ]]
}

@test "respaldo: si grep falla no se da por limpio" {
  no_daemon_doubles
  printf '#!/usr/bin/env bash\ncase "$*" in *AKIA*) exit 2 ;; esac\nexec /usr/bin/grep "$@"\n' > "$WORK/bin/grep"
  chmod +x "$WORK/bin/grep"
  printf 'nota breve sin nada\n' > "$WORK/content"
  run_gate_fallback
  [ "$status" -eq 2 ]
  [[ "$output" == *"regex_check_failed"* ]]
}

# El hook tiene 15 s en settings.json; si se agotan, la escritura sigue adelante.
@test "respaldo: un clasificador lento bloquea antes de que venza el hook" {
  no_daemon_doubles
  printf '#!/usr/bin/env bash\ncat >/dev/null\nsleep 20\necho %s\n' \
    "'{\"label\":\"public\",\"confidence\":0.9}'" > "$WORK/proj/scripts/sovereignty-classify.sh"
  filler 10 > "$WORK/content"
  local start=$SECONDS
  run_gate_fallback
  [ "$status" -eq 2 ]
  [[ "$output" == *"classifier_invalid_output"* ]]
  (( SECONDS - start < 15 ))
}

@test "clasificador: detecta una clave seguida de más de 64 KiB" {
  local f="$WORK/text"
  { printf 'AK''IA0000000000000000\n'
    awk 'BEGIN { for (i = 0; i < 400; i++) { for (j = 0; j < 30; j++) printf "€€"; print "" } }'
  } > "$f"
  [ "$(wc -c < "$f")" -gt 70000 ]
  run env CLAUDE_PROJECT_DIR="$WORK/proj" OLLAMA_URL=http://127.0.0.1:1 LC_ALL=C.UTF-8 \
    bash "$REPO/scripts/sovereignty-classify.sh" --no-cache < "$f"
  [ "$status" -eq 0 ]
  [ "$(jq -r .label <<<"$output")" = "confidential" ]
  [[ "$(jq -c .deterministic_matches <<<"$output")" == *"aws_key"* ]]
}

# ── shield-ner-hook: contenido entero y sin respuesta no es limpio (r1 P2-4) ──

# $1: relleno en caracteres antes del nombre.
run_ner_hook_big() {
  cat > "$WORK/bin/curl" <<'DOUBLE'
#!/usr/bin/env bash
body=""
while (( $# )); do
  case "$1" in -d|--data|--data-binary) body="$2"; shift ;; esac
  shift
done
[[ -z "$body" ]] && { echo '{"status":"ok"}'; exit 0; }
if [[ "$body" == "@-" ]]; then body="$(cat)"; fi
if grep -q 'Zyxal Quorvane' <<<"$body"; then
  echo '{"verdict":"PII_DETECTED","entities":[]}'
else
  echo '{"verdict":"CLEAN","entities":[]}'
fi
DOUBLE
  chmod +x "$WORK/bin/curl"
  { head -c "$1" /dev/zero | tr '\0' 'a'; printf ' Zyxal Quorvane'; } > "$WORK/content"
  jq -nc --rawfile c "$WORK/content" '{tool_input:{file_path:"docs/nota.md",content:$c}}' > "$WORK/input.json"
  run env PATH="$WORK/bin:$PATH" bash "$HOOK" < "$WORK/input.json"
}

@test "hook NER: un nombre detrás de 5000 caracteres bloquea" {
  run_ner_hook_big 6000
  [ "$status" -eq 2 ]
  [[ "$output" == *"Entidades PII detectadas"* ]]
}

@test "hook NER: un nombre en más de 131072 bytes bloquea" {
  run_ner_hook_big 200000
  [ "$status" -eq 2 ]
  [[ "$output" == *"Entidades PII detectadas"* ]]
}

@test "hook NER: daemon vivo que no responde a /scan bloquea" {
  run_hook ''
  [ "$status" -eq 2 ]
  [[ "$output" == *"no completó"* ]]
}

# ── Modelo inglés en el instalador (r1 P2-2) ──────────────────────────────────

@test "instalador: descarga el modelo inglés cuando falta" {
  printf '#!/usr/bin/env bash\necho "$*" >> "%s"\ncase "$*" in *spacy.load*) exit 1 ;; esac\n' \
    "$WORK/py.log" > "$WORK/bin/python3"
  printf '#!/usr/bin/env bash\necho qwen2.5:7b\n' > "$WORK/bin/curl"
  printf '#!/usr/bin/env bash\necho ollama-double\n' > "$WORK/bin/ollama"
  chmod +x "$WORK/bin/"*
  cd "$WORK/proj"
  run env PATH="$WORK/bin:/usr/bin:/bin" bash "$REPO/scripts/savia-shield-setup.sh"
  cd "$REPO" # teardown borra $WORK
  grep -q -- '-m spacy download es_core_news_md' "$WORK/py.log"
  grep -q -- '-m spacy download en_core_web_md' "$WORK/py.log"
}

# ── Cuando Shield no puede analizar, bloquea y explica (decisión 2026-12-23) ──
# Solo destinos públicos. Un fallo del analizador no se anuncia como hallazgo.

@test "sin modelo inglés: el daemon marca qué modelo falta" {
  py main_gate_model_missing
}

@test "sin modelo inglés: destino público bloquea y dice qué instalar, sin hablar de hallazgos" {
  run_gate_hook "$WORK/proj/docs/nota.md" "$(py emit gate missing)"
  [ "$status" -eq 2 ]
  [[ "$output" == *"python3 -m spacy download en_core_web_md"* ]]
  [[ "$output" != *"PII detectado"* ]]
}

@test "sin modelo inglés: con un hallazgo salen los dos mensajes" {
  run_gate_hook "$WORK/proj/docs/nota.md" "$(py emit gate missing-name)"
  [ "$status" -eq 2 ]
  [[ "$output" == *"PII detectado"* ]]
  [[ "$output" == *"spacy download en_core_web_md"* ]]
}

@test "sin modelo inglés: destino privado sigue permitiendo lo que permitía" {
  run_gate_hook "$WORK/proj/vaults/nota.md" "$(py emit gate missing)"
  [ "$status" -eq 0 ]
  run_gate_hook "$WORK/proj/vaults/nota.md" "$(py emit gate missing-name)"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nombres propios permitidos"* ]]
  run_gate_hook "$WORK/proj/vaults/docs/nota.md" "$(py emit gate missing)"
  [ "$status" -eq 0 ]
}

@test "control: un hallazgo con análisis completo no habla de fallo del analizador" {
  run_gate_hook "$WORK/proj/docs/nota.md" \
    '{"verdict":"BLOCK","entities":[{"type":"PERSON","text":"Zyxal Quorvane","action":"BLOCK"}]}'
  [ "$status" -eq 2 ]
  [[ "$output" == *"PII detectado"* ]]
  [[ "$output" != *"no se puede revisar"* ]]
}

# $1: código con el que sale la llamada a /gate.
gate_curl_fails() {
  gate_curl_double
  cat > "$WORK/bin/curl" <<DOUBLE
#!/usr/bin/env bash
case "\$*" in
  */health*) echo '{"status":"ok"}' ;;
  */gate*) cat >/dev/null; exit $1 ;;
esac
DOUBLE
}

# $1: ruta de destino. El contenido es el de $WORK/content.
run_gate_on() {
  jq -nc --arg p "$1" --rawfile c "$WORK/content" \
    '{tool_name:"Write",tool_input:{file_path:$p,content:$c}}' > "$WORK/input.json"
  run env SAVIA_TRUSTED_BIN_DIRS="$WORK/bin:/usr/bin:/bin" \
    SAVIA_WORKSPACE_DIR="$WORK/proj" SAVIA_HOOK_PROFILE=security SAVIA_SHIELD_ENABLED=true \
    bash "$REPO/.claude/hooks/data-sovereignty-gate.sh" < "$WORK/input.json"
}

assert_too_large() {
  [ "$status" -eq 2 ]
  [[ "$output" == *"demasiado grande para revisarlo"* ]]
  [[ "$output" == *"Pártelo"* ]]
  [[ "$output" != *"PII detectado"* ]]
}

@test "tiempo límite: destino público bloquea y pide partir el fichero" {
  gate_curl_fails 28
  filler 10 > "$WORK/content"
  run_gate_on "$WORK/proj/docs/n.md"
  assert_too_large
}

@test "tiempo límite: el mensaje dice que el daemon no respondió a tiempo" {
  gate_curl_fails 28
  filler 10 > "$WORK/content"
  run_gate_on "$WORK/proj/docs/n.md"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no respondió dentro del plazo"* ]]
  # Control: por tamaño no se culpa al daemon.
  gate_curl_double
  filler 45000 > "$WORK/content"
  run_gate_on "$WORK/proj/docs/n.md"
  assert_too_large
  [[ "$output" != *"no respondió"* ]]
}

@test "tiempo límite: destino privado sigue pasando" {
  gate_curl_fails 28
  filler 10 > "$WORK/content"
  run_gate_on "$WORK/proj/vaults/n.md"
  [ "$status" -eq 0 ]
}

@test "control: otro fallo de la llamada al daemon sigue yendo al respaldo" {
  gate_curl_fails 22
  filler 10 > "$WORK/content"
  run_gate_on "$WORK/proj/docs/n.md"
  [ "$status" -eq 0 ]
  [[ "$output" != *"demasiado grande"* ]]
}

# filler: 24 bytes por línea (45000 pasa de 1 MiB; 40000 no llega).
@test "más de 1 MiB: destino público bloquea igual y no se envía al daemon" {
  gate_curl_double
  filler 45000 > "$WORK/content"
  run_gate_on "$WORK/proj/docs/n.md"
  [ "$(wc -c < "$WORK/input.json")" -gt 1048576 ]
  assert_too_large
  [ ! -f "$WORK/gate.log" ]
}

@test "control: por debajo de 1 MiB se envía al daemon y pasa" {
  gate_curl_double
  filler 40000 > "$WORK/content"
  run_gate_on "$WORK/proj/docs/n.md"
  [ "$(wc -c < "$WORK/input.json")" -lt 1048576 ]
  [ -f "$WORK/gate.log" ]
  [ "$status" -eq 0 ]
}

@test "más de 1 MiB: destino privado sigue pasando" {
  gate_curl_double
  filler 45000 > "$WORK/content"
  run_gate_on "$WORK/proj/vaults/n.md"
  [ "$status" -eq 0 ]
}

# ── Respaldo sin daemon: credencial al principio de un contenido grande ────────

@test "respaldo grande: una credencial al principio bloquea; sin ella pasa" {
  no_daemon_doubles
  { printf 'AK''IA0000000000000000\n'; filler 9000; } > "$WORK/content"
  run_gate_on "$WORK/proj/docs/n.md"
  [ "$status" -eq 2 ]
  [[ "$output" == *"aws_key"* ]]
  filler 9000 > "$WORK/content"
  run_gate_on "$WORK/proj/docs/n.md"
  [ "$status" -eq 0 ]
}

# El límite cuenta bytes: menos de 1 MiB en caracteres y más en bytes (UTF-8).
@test "más de 1 MiB en bytes y menos en caracteres: bloquea y no se envía al daemon" {
  export LC_ALL=C.UTF-8
  gate_curl_double
  awk 'BEGIN { for (i = 0; i < 600000; i++) printf "á" }' > "$WORK/content"
  run_gate_on "$WORK/proj/docs/n.md"
  [ "$(wc -m < "$WORK/input.json")" -lt 1048576 ]
  [ "$(wc -c < "$WORK/input.json")" -gt 1048576 ]
  assert_too_large
  [ ! -f "$WORK/gate.log" ]
}

# ── El modelo inglés no bloquea por sí solo un texto español (r1 P1) ─────────

@test "texto español sin nombres: el hallazgo del modelo inglés queda en aviso" {
  py lang_spanish_noise_passes
}

@test "títulos y listas de un documento español heredan su idioma" {
  py lang_headings_take_document_language
}

@test "control: en texto inglés o de idioma dudoso el modelo inglés bloquea" {
  py lang_english_still_blocks
}

@test "control: el modelo español, el glosario y las credenciales bloquean igual" {
  py lang_spanish_model_still_blocks
}

@test "un aviso en una línea española no tapa el bloqueo del mismo nombre en otra" {
  py lang_block_survives_dedupe
}

@test "daemon NER: el ruido inglés no bloquea y no tapa el nombre hallado en español" {
  py lang_ner_daemon
}

# La comprobación con los modelos de verdad no corre en CI, que no los instala. A mano, con un Python que
# tenga Presidio, es_core_news_md y en_core_web_md:
#   <python> -B tests/python/shield_corte_ner_cases.py lang_real_models   (0 = pasa, 3 = sin modelos)
@test "modelos reales: sin los modelos el caso sale 3, nunca da por bueno" {
  run python3 -S -B "$REPO/tests/python/shield_corte_ner_cases.py" lang_real_models
  [ "$status" -eq 3 ]
}
