#!/usr/bin/env bats
# Ref: docs/evidence/barridos/20261127-barrido-aritmetica.md
# Barrido de evaluación aritmética (2026-11-27): cuatro hooks leen un número de
# un fichero de estado en /tmp (o $TMPDIR) y lo meten en $(( )) / (( )) sin
# validarlo. Bash evalúa los índices de array de forma recursiva, así que un
# contenido como 'HOME[$(orden)]' ejecuta la orden con los permisos de la
# operadora. Cualquier usuario local puede plantar ese fichero en /tmp.
# Cada test planta el payload y comprueba que el centinela NO aparece y que el
# hook sigue funcionando con un valor legítimo.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOKS="${ARITH_HOOKS_DIR:-$REPO_ROOT/.claude/hooks}"
  SENTINEL="$BATS_TEST_TMPDIR/pwned"
  PAYLOAD="HOME[\$(touch $SENTINEL)]"
  SID="bats-arith-$$-$RANDOM"
}

teardown() {
  rm -f "/tmp/postponement-judge-${SID}.count"
}

# ── propuestas-index-refresh.sh ──────────────────────────────────────────────

@test "propuestas-index-refresh: lock con payload no ejecuta órdenes" {
  local lock="/tmp/propuestas-index-refresh.lock" backup=""
  if [[ -f "$lock" ]]; then backup="$(cat "$lock")"; fi
  printf '%s\n' "$PAYLOAD" > "$lock" || skip "no se puede escribir $lock (otro usuario)"
  local proj="$BATS_TEST_TMPDIR/proj"
  mkdir -p "$proj/scripts"
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"$proj/docs/propuestas/SE-1.md\"}}' \
    | CLAUDE_PROJECT_DIR='$proj' bash '$HOOKS/propuestas-index-refresh.sh'"
  if [[ -n "$backup" ]]; then printf '%s\n' "$backup" > "$lock"; fi
  [ "$status" -eq 0 ]
  [ ! -e "$SENTINEL" ]
}

@test "propuestas-index-refresh: un lock numérico reciente sigue limitando" {
  local lock="/tmp/propuestas-index-refresh.lock" backup=""
  if [[ -f "$lock" ]]; then backup="$(cat "$lock")"; fi
  date +%s > "$lock" || skip "no se puede escribir $lock (otro usuario)"
  local proj="$BATS_TEST_TMPDIR/proj"
  mkdir -p "$proj/scripts" "$proj/docs/propuestas"
  printf 'touch "%s"\n' "$BATS_TEST_TMPDIR/ran" > "$proj/scripts/propuestas-index-gen.sh"
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"$proj/docs/propuestas/SE-1.md\"}}' \
    | CLAUDE_PROJECT_DIR='$proj' bash '$HOOKS/propuestas-index-refresh.sh'"
  if [[ -n "$backup" ]]; then printf '%s\n' "$backup" > "$lock"; fi
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

# ── cognitive-debt-check.sh ─────────────────────────────────────────────────

@test "cognitive-debt-check: marca de inicio con payload no ejecuta órdenes" {
  local start="$BATS_TEST_TMPDIR/session-start"
  printf '%s\n' "$PAYLOAD" > "$start"
  run env SAVIA_COGNITIVE_MONITOR=on SAVIA_SESSION_START_FILE="$start" \
    bash "$HOOKS/cognitive-debt-check.sh"
  [ "$status" -eq 0 ]
  [ ! -e "$SENTINEL" ]
}

@test "cognitive-debt-check: sesión larga legítima sigue avisando" {
  local start="$BATS_TEST_TMPDIR/session-start"
  echo $(( $(date +%s) - 5 * 3600 )) > "$start"
  run env SAVIA_COGNITIVE_MONITOR=on SAVIA_SESSION_START_FILE="$start" \
    COGNITIVE_DEBT_SESSION_LIMIT=4 bash "$HOOKS/cognitive-debt-check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"COGNITIVE-DEBT WARN"* ]]
}

# ── postponement-judge.sh ───────────────────────────────────────────────────

@test "postponement-judge: contador con payload no ejecuta órdenes" {
  printf '%s\n' "$PAYLOAD" > "/tmp/postponement-judge-${SID}.count"
  run bash -c "printf '%s' '{\"session_id\":\"$SID\",\"stop_hook_active\":false}' \
    | bash '$HOOKS/postponement-judge.sh'"
  [ "$status" -eq 0 ]
  [ ! -e "$SENTINEL" ]
}

@test "postponement-judge: contador numérico en el tope sale sin intervenir" {
  printf '2\n' > "/tmp/postponement-judge-${SID}.count"
  run bash -c "printf '%s' '{\"session_id\":\"$SID\",\"stop_hook_active\":false}' \
    | POSTPONEMENT_JUDGE_MAX=2 bash '$HOOKS/postponement-judge.sh'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ── discovery-order-telemetry.sh ────────────────────────────────────────────

@test "discovery-order-telemetry: estado con payload no ejecuta órdenes" {
  local tmp="$BATS_TEST_TMPDIR/t"; mkdir -p "$tmp"
  printf 'grep,\n%s\n' "$PAYLOAD" > "$tmp/discovery-order-${SID}.state"
  run bash -c "printf '%s' '{\"tool_name\":\"read\",\"session_id\":\"$SID\"}' \
    | TMPDIR='$tmp' SAVIA_DISCOVERY_TELEMETRY_LOG_DIR='$tmp/log' \
      bash '$HOOKS/discovery-order-telemetry.sh'"
  [ "$status" -eq 0 ]
  [ ! -e "$SENTINEL" ]
}

@test "discovery-order-telemetry: estado numérico se incrementa" {
  local tmp="$BATS_TEST_TMPDIR/t"; mkdir -p "$tmp"
  printf 'grep,\n3\n' > "$tmp/discovery-order-${SID}.state"
  run bash -c "printf '%s' '{\"tool_name\":\"read\",\"session_id\":\"$SID\"}' \
    | TMPDIR='$tmp' SAVIA_DISCOVERY_TELEMETRY_LOG_DIR='$tmp/log' \
      bash '$HOOKS/discovery-order-telemetry.sh'"
  [ "$status" -eq 0 ]
  [ "$(tail -1 "$tmp/discovery-order-${SID}.state")" = "4" ]
}
