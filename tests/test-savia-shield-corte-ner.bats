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
  *) printf '%s' "${FAKE_SCAN:-}" ;;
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
