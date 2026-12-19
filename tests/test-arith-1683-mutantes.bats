#!/usr/bin/env bats
# Ref: docs/evidence/mutacion/20261129-pr1683-aritmetica.md
# Auditoría de mutación sobre main de la parte aritmética de la PR #1683
# (barrido de inyección aritmética, L1). Las suites de #1683 solo plantan
# 'HOME[$(touch …)]', que mata el mutante que borra la validación pero no el
# que la debilita (ancla, tope, valor de reserva, base 10). Cada test de aquí
# mata al menos un superviviente de esa auditoría o de mutacion2a (A2-A17).
#
# Entradas por fichero: payload, payload terminado en dígito, '08' (octal),
# '-1', '9999999999999999999' y vacío. ARITH_1683_ROOT apunta a una copia
# mutada del árbol; por defecto, el repo.
#
# discovery-order-telemetry.sh: la PR #1703 cambia la etiqueta que se añade a
# la secuencia (TOOL_NAME → LABEL). Estos tests usan tool_name "read" (no Bash),
# así que LABEL = TOOL_NAME y no dependen de esas líneas.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  ROOT="${ARITH_1683_ROOT:-$REPO_ROOT}"
  HOOKS="$ROOT/.claude/hooks"
  SENTINEL="$BATS_TEST_TMPDIR/pwned"
  PAYLOAD="HOME[\$(touch $SENTINEL)]"
  # Termina en dígito: atraviesa una regex sin '^'.
  PAYLOAD1="${PAYLOAD}1"
  BIG="9999999999999999999"
  SID="bats-1683-$$-$RANDOM"
  PROJ="$BATS_TEST_TMPDIR/proj"
  mkdir -p "$PROJ/data"
}

teardown() {
  rm -f "/tmp/postponement-judge-${SID}.count"
}

# ── confidence-calibrate.sh ─────────────────────────────────────────────────
# Cada caso: una entrada hostil más una legítima (90, éxito). La hostil debe
# ignorarse con aviso y el total contar solo la legítima.

cc_report() {
  jq -cn --arg c "$1" '{confidence:$c, success:true}' > "$PROJ/data/confidence-log.jsonl"
  echo '{"confidence":90,"success":true}' >> "$PROJ/data/confidence-log.jsonl"
  run env PROJECT_ROOT="$PROJ" bash "$ROOT/scripts/confidence-calibrate.sh" report
}

@test "confidence-calibrate: payload terminado en dígito se ignora sin ejecutar" {
  cc_report "$PAYLOAD1"
  [ ! -e "$SENTINEL" ]
  [ "$status" -eq 0 ]
  [[ "$output" == *"ignorada"* ]]
  [[ "$output" == *"Total Resolutions: 1"* ]]
}

@test "confidence-calibrate: '-1' se ignora" {
  cc_report "-1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ignorada"* ]]
  [[ "$output" == *"Total Resolutions: 1"* ]]
}

@test "confidence-calibrate: 9999999999999999999 se ignora (no desborda a negativo)" {
  cc_report "$BIG"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ignorada"* ]]
  [[ "$output" == *"Total Resolutions: 1"* ]]
  [[ "$output" == *"| <60% | 0 |"* ]]
}

@test "confidence-calibrate: vacío se ignora" {
  cc_report ""
  [ "$status" -eq 0 ]
  [[ "$output" == *"ignorada"* ]]
  [[ "$output" == *"Total Resolutions: 1"* ]]
}

@test "confidence-calibrate: 101 y 999 se ignoran (tope 100)" {
  printf '%s\n' '{"confidence":101,"success":true}' '{"confidence":999,"success":true}' \
    '{"confidence":50,"success":true}' > "$PROJ/data/confidence-log.jsonl"
  run env PROJECT_ROOT="$PROJ" bash "$ROOT/scripts/confidence-calibrate.sh" report
  [ "$status" -eq 0 ]
  [[ "$output" == *"Total Resolutions: 1"* ]]
  [[ "$output" == *"| ≥80% | 0 |"* ]]
}

@test "confidence-calibrate: '08' se lee en base 10 y cae en la banda baja" {
  cc_report "08"
  [ "$status" -eq 0 ]
  [[ "$output" != *"ignorada"* ]]
  [[ "$output" == *"Total Resolutions: 2"* ]]
  [[ "$output" == *"| <60% | 1 | 1 |"* ]]
  [[ "$output" == *"| ≥80% | 1 | 1 |"* ]]
}

# ── contract-pin.sh ─────────────────────────────────────────────────────────

cp_pin() {
  local cat="$BATS_TEST_TMPDIR/contract-digests.json"
  printf '{"x":%s}\n' "$RANDOM" > "$BATS_TEST_TMPDIR/c.json"
  jq -n --arg v "$1" '{demo:{current:{digest:"sha256:viejo",version:$v,path:"c.json"}}}' > "$cat"
  run env CONTRACT_DIGESTS_FILE="$cat" bash "$ROOT/scripts/contract-pin.sh" \
    pin demo --path "$BATS_TEST_TMPDIR/c.json"
  CP_CAT="$cat"
}

@test "contract-pin: versión '08' se lee en base 10 y sube a 9" {
  cp_pin "08"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.demo.current.version' "$CP_CAT")" = "9" ]
}

@test "contract-pin: versión con payload falla con diagnóstico de versión no entera" {
  cp_pin "$PAYLOAD1"
  [ ! -e "$SENTINEL" ]
  [ "$status" -ne 0 ]
  [[ "$output" == *"versión no entera"* ]]
}

@test "contract-pin: versión '-1' falla cerrado" {
  cp_pin "-1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"versión no entera"* ]]
  [ "$(jq -r '.demo.current.digest' "$CP_CAT")" = "sha256:viejo" ]
}

@test "contract-pin: versión vacía falla cerrado" {
  cp_pin ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"versión no entera"* ]]
  [ "$(jq -r '.demo.current.digest' "$CP_CAT")" = "sha256:viejo" ]
}

# ── propuestas-index-refresh.sh ─────────────────────────────────────────────
# Lock corrupto = sin lock: el generador se ejecuta (LAST=0).

pir_run() {
  local lock="/tmp/propuestas-index-refresh.lock" backup=""
  if [[ -f "$lock" ]]; then backup="$(cat "$lock")"; fi
  printf '%s\n' "$1" > "$lock" || skip "no se puede escribir $lock (otro usuario)"
  mkdir -p "$PROJ/scripts" "$PROJ/docs/propuestas"
  printf 'touch "%s"\n' "$BATS_TEST_TMPDIR/ran" > "$PROJ/scripts/propuestas-index-gen.sh"
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"$PROJ/docs/propuestas/SE-1.md\"}}' \
    | CLAUDE_PROJECT_DIR='$PROJ' bash '$HOOKS/propuestas-index-refresh.sh'"
  if [[ -n "$backup" ]]; then printf '%s\n' "$backup" > "$lock"; else rm -f "$lock"; fi
}

@test "propuestas-index-refresh: lock con payload terminado en dígito no ejecuta y refresca" {
  pir_run "$PAYLOAD1"
  [ ! -e "$SENTINEL" ]
  [ "$status" -eq 0 ]
  [ -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "propuestas-index-refresh: lock con payload cuenta como ausente y refresca" {
  pir_run "$PAYLOAD"
  [ ! -e "$SENTINEL" ]
  [ -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "propuestas-index-refresh: lock '-1', vacío y 19 dígitos refrescan" {
  for v in "-1" "" "$BIG"; do
    rm -f "$BATS_TEST_TMPDIR/ran"
    pir_run "$v"
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/ran" ]
  done
}

@test "propuestas-index-refresh: lock de 20 dígitos que desborda a 'ahora' no bloquea el refresco" {
  # 2^64 + ahora: sin tope de longitud, bash lo reduce módulo 2^64 a 'ahora'.
  pir_run "$(echo "18446744073709551616 + $(date +%s)" | bc)"
  [ "$status" -eq 0 ]
  [ -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "propuestas-index-refresh: lock '08' refresca y sale 0" {
  pir_run "08"
  [ "$status" -eq 0 ]
  [ -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "propuestas-index-refresh: pir_run sin lock previo no deja el lock global plantado" {
  # El lock es global (/tmp): dejar '08' rompería cada ejecución real del hook.
  local lock="/tmp/propuestas-index-refresh.lock" saved=""
  if [[ -f "$lock" ]]; then saved="$(cat "$lock")"; fi
  rm -f "$lock" || skip "no se puede borrar $lock (otro usuario)"
  pir_run "08"
  local left="no"; [[ -e "$lock" ]] && left="sí"
  if [[ -n "$saved" ]]; then printf '%s\n' "$saved" > "$lock"; else rm -f "$lock"; fi
  [ "$left" = "no" ]
}

# ── cognitive-debt-check.sh ─────────────────────────────────────────────────
# Marca corrupta = sesión que empieza ahora: sin aviso (no 56 años de sesión).

cdc_run() {
  local start="$BATS_TEST_TMPDIR/session-start"
  printf '%s\n' "$1" > "$start"
  run env SAVIA_COGNITIVE_MONITOR=on SAVIA_SESSION_START_FILE="$start" \
    COGNITIVE_DEBT_SESSION_LIMIT=4 bash "$HOOKS/cognitive-debt-check.sh"
}

@test "cognitive-debt-check: marca con payload terminado en dígito no ejecuta ni avisa" {
  cdc_run "$PAYLOAD1"
  [ ! -e "$SENTINEL" ]
  [ "$status" -eq 0 ]
  [[ "$output" != *"COGNITIVE-DEBT WARN"* ]]
}

@test "cognitive-debt-check: marca corrupta no dispara el aviso de sesión larga" {
  for v in "$PAYLOAD" "-1" "" "$BIG" "basura"; do
    cdc_run "$v"
    [ "$status" -eq 0 ]
    [[ "$output" != *"COGNITIVE-DEBT WARN"* ]]
  done
  [ ! -e "$SENTINEL" ]
}

@test "cognitive-debt-check: marca de 20 dígitos que desborda a hace 5 h no avisa" {
  cdc_run "$(echo "18446744073709551616 + $(date +%s) - 5 * 3600" | bc)"
  [ "$status" -eq 0 ]
  [[ "$output" != *"COGNITIVE-DEBT WARN"* ]]
}

@test "cognitive-debt-check: marca '08' sale 0 sin aviso" {
  cdc_run "08"
  [ "$status" -eq 0 ]
  [[ "$output" != *"COGNITIVE-DEBT WARN"* ]]
}

# ── postponement-judge.sh ───────────────────────────────────────────────────
# Con un transcript que aplaza sin justificar, el juez interviene salvo tope.

pj_transcript() {
  local tr="$BATS_TEST_TMPDIR/transcript.jsonl"
  jq -cn '{type:"assistant", message:{content:[{type:"text", text:"Lo dejamos para mañana."}]}}' > "$tr"
  printf '%s' "$tr"
}

pj_run() { # $1 = contenido del contador (o "__none__"), resto = entorno extra
  local c="$1"; shift
  local tr; tr="$(pj_transcript)"
  if [[ "$c" != "__none__" ]]; then printf '%s\n' "$c" > "/tmp/postponement-judge-${SID}.count"; fi
  run env "$@" bash -c "printf '%s' '{\"session_id\":\"$SID\",\"stop_hook_active\":false,\"transcript_path\":\"$tr\"}' \
    | bash '$HOOKS/postponement-judge.sh'"
}

@test "postponement-judge: sin contador, un aplazamiento se bloquea (control)" {
  pj_run "__none__"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision": "block"'* ]]
}

@test "postponement-judge: contador corrupto cuenta como tope y no interviene" {
  for v in "$PAYLOAD" "$PAYLOAD1" "-1" "" "$BIG" "basura"; do
    pj_run "$v"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  [ ! -e "$SENTINEL" ]
}

@test "postponement-judge: POSTPONEMENT_JUDGE_MAX con payload no ejecuta y vale 2" {
  pj_run "1" POSTPONEMENT_JUDGE_MAX="$PAYLOAD"
  [ ! -e "$SENTINEL" ]
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision": "block"'* ]]
  pj_run "2" POSTPONEMENT_JUDGE_MAX="$PAYLOAD"
  [ -z "$output" ]
}

@test "postponement-judge: POSTPONEMENT_JUDGE_MAX con payload terminado en dígito no ejecuta y vale 2" {
  pj_run "1" POSTPONEMENT_JUDGE_MAX="$PAYLOAD1"
  [ ! -e "$SENTINEL" ]
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision": "block"'* ]]
  pj_run "2" POSTPONEMENT_JUDGE_MAX="$PAYLOAD1"
  [ ! -e "$SENTINEL" ]
  [ -z "$output" ]
}

@test "postponement-judge: POSTPONEMENT_JUDGE_MAX de 20 cifras que desborda a 1 vale 2" {
  # 2^64 + 1: sin tope de longitud, bash lo reduce a 1 y el contador 1 ya no interviene.
  pj_run "1" POSTPONEMENT_JUDGE_MAX="18446744073709551617"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision": "block"'* ]]
}

# ── discovery-order-telemetry.sh ────────────────────────────────────────────

dot_run() { # $1 = contenido del estado (dos líneas), resto = entorno extra
  local st="$1"; shift
  DOT_TMP="$BATS_TEST_TMPDIR/t"; mkdir -p "$DOT_TMP"
  printf '%s' "$st" > "$DOT_TMP/discovery-order-${SID}.state"
  run env "$@" bash -c "printf '%s' '{\"tool_name\":\"read\",\"session_id\":\"$SID\"}' \
    | TMPDIR='$DOT_TMP' SAVIA_DISCOVERY_TELEMETRY_LOG_DIR='$DOT_TMP/log' \
      bash '$HOOKS/discovery-order-telemetry.sh'"
  DOT_STATE="$DOT_TMP/discovery-order-${SID}.state"
}

@test "discovery-order-telemetry: COUNT corrupto descarta también la secuencia" {
  for v in "$PAYLOAD1" "-1" "" "$BIG" "basura"; do
    dot_run "$(printf 'grep,glob,\n%s\n' "$v")"
    [ "$status" -eq 0 ]
    [ "$(head -1 "$DOT_STATE")" = "read," ]
    [ "$(tail -1 "$DOT_STATE")" = "1" ]
  done
  [ ! -e "$SENTINEL" ]
}

@test "discovery-order-telemetry: MAX_TOOLS con payload terminado en dígito no ejecuta y vale 12" {
  dot_run "$(printf 'grep,\n3\n')" SAVIA_DISCOVERY_TELEMETRY_MAX_TOOLS="$PAYLOAD1"
  [ ! -e "$SENTINEL" ]
  [ "$status" -eq 0 ]
  [ "$(head -1 "$DOT_STATE")" = "grep,read," ]
  [ "$(tail -1 "$DOT_STATE")" = "4" ]
  dot_run "$(printf 'grep,\n12\n')" SAVIA_DISCOVERY_TELEMETRY_MAX_TOOLS="$PAYLOAD1"
  [ ! -e "$SENTINEL" ]
  [ "$(head -1 "$DOT_STATE")" = "read," ]
  [ "$(tail -1 "$DOT_STATE")" = "1" ]
}

@test "discovery-order-telemetry: MAX_TOOLS de 20 cifras que desborda a 2 vale 12" {
  # 2^64 + 2: sin tope de longitud, bash lo reduce a 2 y la ventana se cerraría con COUNT 3.
  dot_run "$(printf 'grep,\n3\n')" SAVIA_DISCOVERY_TELEMETRY_MAX_TOOLS="18446744073709551618"
  [ "$status" -eq 0 ]
  [ "$(head -1 "$DOT_STATE")" = "grep,read," ]
  [ "$(tail -1 "$DOT_STATE")" = "4" ]
}

@test "discovery-order-telemetry: MAX_TOOLS con payload no ejecuta y vale 12" {
  dot_run "$(printf 'grep,\n3\n')" SAVIA_DISCOVERY_TELEMETRY_MAX_TOOLS="$PAYLOAD"
  [ ! -e "$SENTINEL" ]
  [ "$status" -eq 0 ]
  [ "$(head -1 "$DOT_STATE")" = "grep,read," ]
  [ "$(tail -1 "$DOT_STATE")" = "4" ]
  dot_run "$(printf 'grep,\n12\n')" SAVIA_DISCOVERY_TELEMETRY_MAX_TOOLS="$PAYLOAD"
  [ "$(head -1 "$DOT_STATE")" = "read," ]
  [ "$(tail -1 "$DOT_STATE")" = "1" ]
}
