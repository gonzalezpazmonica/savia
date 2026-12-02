#!/usr/bin/env bats
# test-hooks-saneado-argv.bats — clase L2: un dato nunca forma parte del
# texto de un programa.
#
# Los dos hooks que sanean contenido no confiable
# (.claude/hooks/context-sanitize-input.sh y memory-write-sanitize.sh)
# escriben telemetría con un programa Python. Ningún valor (contenido
# analizado, modo, redteam, puntuación, motivo) puede cambiar ese programa:
# se comprueba que no se ejecuta código, que la línea de telemetría es JSON
# válido, que cada campo conserva su valor real y que la decisión es la misma
# que con la entrada sin inyección.

SANITIZE_HOOK="${BATS_TEST_DIRNAME}/../.claude/hooks/context-sanitize-input.sh"
MEMORY_HOOK="${BATS_TEST_DIRNAME}/../.claude/hooks/memory-write-sanitize.sh"

BIDI_RLO=$'\xe2\x80\xae'

setup() {
  # Espacio de trabajo aislado: el normalizador real y el log fuera del repo.
  export CLAUDE_PROJECT_DIR="${BATS_TEST_TMPDIR}/ws"
  mkdir -p "$CLAUDE_PROJECT_DIR"
  ln -sfn "${BATS_TEST_DIRNAME}/../scripts" "$CLAUDE_PROJECT_DIR/scripts"
  export SAVIA_HARDENING_LOG="out/telemetry.jsonl"
  export SAVIA_HARDENING="on"
  export SAVIA_SANITIZE_INPUT="warn"
  export SAVIA_MEMORY_WRITE_SANITIZE="warn"
  export SAVIA_REDTEAM_MODE="off"
  CENTINELA="${BATS_TEST_TMPDIR}/centinela"
  INYECCIONES=(
    "'''"
    "a'b\"c\\"
    "x', 'decision': 'ALLOW"
    $'linea1\nlinea2'
    "__import__('os').system('touch ${CENTINELA}')"
    "''')+str(__import__('os').system('touch ${CENTINELA}'))+('''"
    "'+str(__import__('os').system('touch ${CENTINELA}'))+'"
  )
}

# Ruta absoluta del log (los hooks lo resuelven contra CLAUDE_PROJECT_DIR).
_log() { printf '%s/%s' "$CLAUDE_PROJECT_DIR" "$SAVIA_HARDENING_LOG"; }

_payload_write() {
  jq -cn --arg c "$1" '{tool_name:"Write",tool_input:{content:$c}}'
}

_payload_memory() {
  jq -cn --arg c "bash scripts/memory-store.sh save clave $1" \
    '{tool_name:"Bash",tool_input:{command:$c}}'
}

# Ejecuta el hook con un log limpio y deja la última línea en $LINEA.
_correr() {
  local hook="$1" payload="$2"
  mkdir -p "$(dirname "$(_log)")"
  : > "$(_log)"
  run bash "$hook" <<< "$payload"
  LINEA="$(tail -n 1 "$(_log)" 2>/dev/null || true)"
}

_campo() { printf '%s' "$LINEA" | jq -r ".$1"; }

# ── Contenido hostil en el texto analizado ──────────────────────────────────

@test "context-sanitize: contenido hostil no ejecuta código ni cambia la telemetría" {
  _correr "$SANITIZE_HOOK" "$(_payload_write "texto normal")"
  [ "$status" -eq 0 ]
  local base_dec; base_dec="$(_campo decision)"
  [ "$base_dec" = "PASS" ]
  for iny in "${INYECCIONES[@]}"; do
    _correr "$SANITIZE_HOOK" "$(_payload_write "texto normal $iny")"
    [ "$status" -eq 0 ]
    [ ! -e "$CENTINELA" ]
    printf '%s' "$LINEA" | jq -e . >/dev/null
    [ "$(_campo decision)" = "$base_dec" ]
    [ "$(_campo hook)" = "context-sanitize-input" ]
    [ "$(_campo mode)" = "warn" ]
    [ "$(_campo redteam)" = "off" ]
    [ "$(_campo score)" = "0" ]
  done
}

@test "memory-write: contenido hostil no ejecuta código ni cambia la telemetría" {
  _correr "$MEMORY_HOOK" "$(_payload_memory "texto normal")"
  [ "$status" -eq 0 ]
  local base_dec; base_dec="$(_campo decision)"
  [ "$base_dec" = "PASS" ]
  for iny in "${INYECCIONES[@]}"; do
    _correr "$MEMORY_HOOK" "$(_payload_memory "texto normal $iny")"
    [ "$status" -eq 0 ]
    [ ! -e "$CENTINELA" ]
    printf '%s' "$LINEA" | jq -e . >/dev/null
    [ "$(_campo decision)" = "$base_dec" ]
    [ "$(_campo hook)" = "memory-write-sanitize" ]
    [ "$(_campo mode)" = "warn" ]
    [ "$(_campo redteam)" = "off" ]
  done
}

# ── Valores hostiles en la configuración que llega a la telemetría ──────────

@test "context-sanitize: SAVIA_REDTEAM_MODE hostil se registra literal y no altera la decisión" {
  for iny in "${INYECCIONES[@]}"; do
    export SAVIA_REDTEAM_MODE="$iny"
    _correr "$SANITIZE_HOOK" "$(_payload_write "texto normal")"
    [ "$status" -eq 0 ]
    [ ! -e "$CENTINELA" ]
    printf '%s' "$LINEA" | jq -e . >/dev/null
    [ "$(_campo decision)" = "PASS" ]
    [ "$(_campo redteam)" = "$iny" ]
    [ "$(_campo evidence)" = "score=0" ]
  done
}

@test "memory-write: SAVIA_REDTEAM_MODE hostil se registra literal y no altera la decisión" {
  for iny in "${INYECCIONES[@]}"; do
    export SAVIA_REDTEAM_MODE="$iny"
    _correr "$MEMORY_HOOK" "$(_payload_memory "texto normal")"
    [ "$status" -eq 0 ]
    [ ! -e "$CENTINELA" ]
    printf '%s' "$LINEA" | jq -e . >/dev/null
    [ "$(_campo decision)" = "PASS" ]
    [ "$(_campo redteam)" = "$iny" ]
    [ "$(_campo evidence)" = "score=0" ]
  done
}

# ── El texto analizado tampoco puede pasar por opción del normalizador ──────

@test "context-sanitize block: contenido que empieza por guion con bidi se bloquea igual" {
  export SAVIA_SANITIZE_INPUT="block"
  _correr "$SANITIZE_HOOK" "$(_payload_write "hola${BIDI_RLO}mundo")"
  [ "$status" -eq 2 ]
  _correr "$SANITIZE_HOOK" "$(_payload_write "--hola${BIDI_RLO}mundo")"
  [ "$status" -eq 2 ]
  [ "$(_campo decision)" = "BIDI_BLOCK" ]
}

@test "memory-write block: orden que empieza por guion con bidi se bloquea igual" {
  export SAVIA_MEMORY_WRITE_SANITIZE="block"
  local p
  p="$(jq -cn --arg c "--memory-store:save:hola${BIDI_RLO}" \
    '{tool_name:"Bash",tool_input:{command:$c}}')"
  _correr "$MEMORY_HOOK" "$p"
  [ "$status" -eq 2 ]
  [ "$(_campo decision)" = "MEMORY_WRITE_BLOCK" ]
}

# ── Entrada normal: mismo formato de línea que antes ────────────────────────

@test "formato de telemetría para entrada normal: mismas claves y orden" {
  _correr "$SANITIZE_HOOK" "$(_payload_write "texto normal")"
  [ "$(printf '%s' "$LINEA" | jq -c 'keys_unsorted')" = '["ts","layer","hook","decision","evidence","score","bidi","mode","redteam"]' ]
  [ "$(printf '%s' "$LINEA" | jq -r '.score | type')" = "number" ]
  _correr "$MEMORY_HOOK" "$(_payload_memory "texto normal")"
  [ "$(printf '%s' "$LINEA" | jq -c 'keys_unsorted')" = '["ts","layer","hook","decision","evidence","score","bidi","mode","redteam"]' ]
  [ "$(printf '%s' "$LINEA" | jq -r '.score | type')" = "number" ]
}
