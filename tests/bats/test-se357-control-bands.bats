#!/usr/bin/env bats
# test-se357-control-bands.bats — BATS tests for SE-357 Control Bands
# Ref: SE-357 — detección determinista + tiers σ + cierre del loop

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export TMP_HISTORY="$(mktemp -d)"
  mkdir -p "$TMP_HISTORY/scripts"
  cp "$REPO_ROOT/scripts/control-band-detect.sh" "$REPO_ROOT/scripts/control-band-agent.sh" "$TMP_HISTORY/scripts/"
  cp "$REPO_ROOT/control-bands.yaml" "$TMP_HISTORY/"
  REPO_ROOT="$TMP_HISTORY"
  DETECT="$REPO_ROOT/scripts/control-band-detect.sh"
  AGENT="$REPO_ROOT/scripts/control-band-agent.sh"
  export REPO_ROOT DETECT AGENT
  # historial aislado
}

teardown() {
  if [[ -d "${TMP_HISTORY:-}" ]]; then
    rm -rf "$TMP_HISTORY"
  fi
}

# ── T1: detector ──────────────────────────────────────────────────────────────

@test "detector --dry-run no invoca nada" {
  run bash "$DETECT" --metric session_error_rate --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"DRY-RUN"* ]]
}

@test "detector requiere --metric" {
  run bash "$DETECT"
  [[ "$status" -ne 0 ]]
}

@test "detector métrica no soportada → error" {
  run bash "$DETECT" --metric inexistente_metric
  [[ "$status" -ne 0 ]]
}

@test "detector rechaza fuentes ausentes" {
  for metric in ci_test_failure_rate telemetry_anomaly session_error_rate; do
    run bash "$DETECT" --metric "$metric"
    [[ "$status" -ne 0 ]]
  done
}

@test "detector evalúa ambos lados del umbral" {
  mkdir -p "$REPO_ROOT/data/ci-duration"
  printf '%s\n' '{"ts":"a"}' > "$REPO_ROOT/data/ci-duration/failures.jsonl"
  printf 'metric: ci_test_failure_rate\n  threshold: 1\n' > "$REPO_ROOT/config.yaml"
  run bash "$DETECT" --metric ci_test_failure_rate --config "$REPO_ROOT/config.yaml"
  [[ "$status" -eq 0 ]]
  echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["breached"] is True and d["threshold"] == 1'
  printf 'metric: ci_test_failure_rate\n  threshold: 2\n' > "$REPO_ROOT/config.yaml"
  run bash "$DETECT" --metric ci_test_failure_rate --config "$REPO_ROOT/config.yaml"
  [[ "$status" -eq 0 ]]
  echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["breached"] is False and d["threshold"] == 2'
}

@test "detector rechaza umbral NaN" {
  mkdir -p "$REPO_ROOT/data/ci-duration"
  printf '%s\n' '{"ts":"a"}' > "$REPO_ROOT/data/ci-duration/failures.jsonl"
  printf 'metric: ci_test_failure_rate\n  threshold: NaN\n' > "$REPO_ROOT/config.yaml"
  run bash "$DETECT" --metric ci_test_failure_rate --config "$REPO_ROOT/config.yaml"
  [[ "$status" -ne 0 ]]
}

@test "agente rechaza métrica con traversal sin escribir" {
  run bash "$AGENT" --metric 'x/../../../../outside' --sigma 1.5
  [[ "$status" -ne 0 ]]
  [[ ! -e "$REPO_ROOT/data/control-bands/history.jsonl" ]]
}

@test "agente rechaza directorio de diagnóstico enlazado fuera" {
  mkdir -p "$REPO_ROOT/output" "$TMP_HISTORY/elsewhere"
  ln -s "$TMP_HISTORY/elsewhere" "$REPO_ROOT/output/research"
  run bash "$AGENT" --metric ci_test_failure_rate --sigma 1.5
  [[ "$status" -ne 0 ]]
  [[ -z "$(ls -A "$TMP_HISTORY/elsewhere")" ]]
}

@test "fuentes vacías fallan para cada métrica" {
  mkdir -p "$REPO_ROOT/data/ci-duration" "$REPO_ROOT/output"
  touch "$REPO_ROOT/data/ci-duration/failures.jsonl" "$REPO_ROOT/output/telemetry-events.jsonl" "$REPO_ROOT/output/session-action-log.jsonl"
  for metric in ci_test_failure_rate telemetry_anomaly session_error_rate; do
    run bash "$DETECT" --metric "$metric"
    [[ "$status" -ne 0 ]]
  done
}

@test "AC-4: detector no contiene invocaciones LLM" {
  # solo comentarios/refs; invocaciones reales de API/modelo prohibidas
  run grep -inE "curl[[:space:]]+.*claude|claude[[:space:]]+-p|/claude[^a-zA-Z]|api[_-]?key[[:space:]]*=|request[[:space:]]+to[[:space:]]+.*model" "$DETECT"
  [[ "$status" -ne 0 ]]
}

# ── T2: agente tiers ──────────────────────────────────────────────────────────

@test "1σ → action log (sin escribir intent)" {
  run bash "$AGENT" --metric ci_test_failure_rate --sigma 0.5
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"1sigma"* ]]
  [[ "$output" == *"log"* ]]
}

@test "2σ → action diagnose (escribe diagnóstico read-only)" {
  run bash "$AGENT" --metric ci_test_failure_rate --sigma 1.5
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"2sigma"* ]]
  [[ "$output" == *"diagnose"* ]]
}

@test "3σ → action propose (escribe intent.md)" {
  run bash "$AGENT" --metric ci_test_failure_rate --sigma 2.5
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"3sigma"* ]]
  [[ "$output" == *"propose"* ]]
  # intent.md creado
  run bash -c "ls $REPO_ROOT/intent/*control-band* 2>/dev/null | wc -l"
  [[ "${lines[0]}" -ge 1 ]]
}

@test "3σ intent.md tiene formato Stage 1 (Intent/Outcome/Affected)" {
  bash "$AGENT" --metric ci_test_failure_rate --sigma 3.0 >/dev/null 2>&1
  local intent_file
  intent_file=$(ls "$REPO_ROOT"/intent/*control-band* 2>/dev/null | head -1)
  [[ -n "$intent_file" ]]
  grep -q "^# Intent:" "$intent_file"
  grep -q "Outcome propuesto" "$intent_file"
  grep -q "Sistemas afectados" "$intent_file"
}

@test "historial append-only crece" {
  bash "$AGENT" --metric ci_test_failure_rate --sigma 0.3 >/dev/null 2>&1
  bash "$AGENT" --metric ci_test_failure_rate --sigma 2.2 >/dev/null 2>&1
  local count
  count=$(wc -l < "$REPO_ROOT/data/control-bands/history.jsonl")
  [[ "$count" -ge 2 ]]
}

@test "agente requiere --metric y --sigma" {
  run bash "$AGENT" --metric solo
  [[ "$status" -ne 0 ]]
}

@test "config ausente → fail-closed" {
  run bash "$DETECT" --metric ci_test_failure_rate --config /tmp/no-such-config.yaml
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"Fail-closed"* ]]
}
