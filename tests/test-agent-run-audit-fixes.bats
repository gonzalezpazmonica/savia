#!/usr/bin/env bats
# tests/test-agent-run-audit-fixes.bats — auditoría externa 2026-12-11 de los
bats_require_minimum_version 1.5.0
# scripts de registro de runs (agent-run-logger, agent-run-report,
# agent-run-log, agent-journal). Comprueba salida Y código de retorno.

LOGGER="${BATS_TEST_DIRNAME}/../scripts/agent-run-logger.sh"
REPORT="${BATS_TEST_DIRNAME}/../scripts/agent-run-report.sh"
RUNLOG="${BATS_TEST_DIRNAME}/../scripts/agent-run-log.sh"
JOURNAL_SRC="${BATS_TEST_DIRNAME}/../scripts/agent-journal.sh"

setup() {
  TMP_DIR="$(mktemp -d)"
  export TMP_DIR
  export AGENT_ACTUALS_LOG="$TMP_DIR/agent-actuals.jsonl"
  export SAVIA_WORKSPACE_DIR="$TMP_DIR"
}

teardown() {
  [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]] && rm -rf "$TMP_DIR"
}

# ── P1: start no declara éxito si no puede registrar ────────────────────────
@test "logger start: log imposible -> codigo != 0 y sin run_id en stdout" {
  export AGENT_ACTUALS_LOG="/dev/null/imposible.jsonl"
  run --separate-stderr bash "$LOGGER" start audit-agent task
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "logger start: log de solo lectura -> codigo != 0 y sin run_id" {
  : > "$AGENT_ACTUALS_LOG"
  chmod 444 "$AGENT_ACTUALS_LOG"
  [ ! -w "$AGENT_ACTUALS_LOG" ] || skip "se ejecuta como root: chmod no impide escribir"
  run --separate-stderr bash "$LOGGER" start audit-agent task
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

# ── P1: el informe falla cerrado ante ausencia o corrupcion ─────────────────
@test "report: fichero ausente -> codigo != 0" {
  rm -f "$AGENT_ACTUALS_LOG"
  run bash "$REPORT" summary
  [ "$status" -ne 0 ]
  echo "$output" | grep -qi "no telemetry\|not found\|missing"
}

@test "report: linea corrupta con schema_version -> codigo != 0 y no dice 0 runs" {
  RUN_ID="$(bash "$LOGGER" start ok-agent task)"
  printf '%s\n' '{"schema_version":"2", CORRUPTO' >> "$AGENT_ACTUALS_LOG"
  run bash "$REPORT" summary
  [ "$status" -ne 0 ]
  ! echo "$output" | grep -q "Total SE-148 runs: 0"
}

@test "report: fichero vacio sigue siendo codigo 0 (sin registros, no corrupto)" {
  : > "$AGENT_ACTUALS_LOG"
  run bash "$REPORT" summary
  [ "$status" -eq 0 ]
}

# ── P2: TSV no se puede falsificar con tabuladores o saltos de linea ────────
@test "run-log start: --run-id con tabuladores se rechaza y no escribe fila" {
  export AGENT_RUN_LOG_DIR="$TMP_DIR/out"
  export AGENT_RUN_LOG_FILE="$TMP_DIR/out/log.tsv"
  run bash "$RUNLOG" start --run-id "$(printf 'r1\tx\tkeep\t9')" --task t --hypothesis h
  [ "$status" -ne 0 ]
  ! grep -q "keep" "$AGENT_RUN_LOG_FILE" 2>/dev/null
}

@test "run-log start: task e hypothesis con salto de linea se rechazan" {
  export AGENT_RUN_LOG_DIR="$TMP_DIR/out"
  export AGENT_RUN_LOG_FILE="$TMP_DIR/out/log.tsv"
  run bash "$RUNLOG" start --run-id r1 --task "$(printf 'a\nb')" --hypothesis h
  [ "$status" -ne 0 ]
  run bash "$RUNLOG" start --run-id r1 --task t --hypothesis "$(printf 'a\tb')"
  [ "$status" -ne 0 ]
  [ "$(grep -c '^r1' "$AGENT_RUN_LOG_FILE" 2>/dev/null || true)" = "0" ]
}

@test "run-log keep: description con tabulador se rechaza" {
  export AGENT_RUN_LOG_DIR="$TMP_DIR/out"
  export AGENT_RUN_LOG_FILE="$TMP_DIR/out/log.tsv"
  bash "$RUNLOG" start --run-id r1 --task t --hypothesis h
  run bash "$RUNLOG" keep --run-id r1 --task t --commit c --score 1 --description "$(printf 'x\ty')"
  [ "$status" -ne 0 ]
}

# ── P2: actualizacion concurrente no pierde entradas ────────────────────────
@test "logger: starts y tool-calls concurrentes no pierden entradas" {
  RUN_ID="$(bash "$LOGGER" start base-agent task)"
  for i in $(seq 1 12); do
    bash "$LOGGER" tool-call "$RUN_ID" bash ok >/dev/null 2>&1 &
    bash "$LOGGER" start "par-$i" task >/dev/null 2>&1 &
  done
  wait
  [ "$(grep -c '"agent":"par-' "$AGENT_ACTUALS_LOG")" -eq 12 ]
  CALLS="$(grep -F "\"run_id\":\"$RUN_ID\"" "$AGENT_ACTUALS_LOG" | jq -r '.tools_invoked.bash')"
  [ "$CALLS" -eq 12 ]
}

# ── P2: el journal no sigue enlaces simbolicos ──────────────────────────────
make_journal_tree() {
  mkdir -p "$TMP_DIR/repo/scripts" "$TMP_DIR/repo/output" "$TMP_DIR/ajeno"
  cp "$JOURNAL_SRC" "$TMP_DIR/repo/scripts/agent-journal.sh"
}

@test "journal append: output/agent-runs como symlink -> rechazo y nada escrito fuera" {
  make_journal_tree
  ln -s "$TMP_DIR/ajeno" "$TMP_DIR/repo/output/agent-runs"
  run bash "$TMP_DIR/repo/scripts/agent-journal.sh" append --actor a --action x
  [ "$status" -ne 0 ]
  [ -z "$(find "$TMP_DIR/ajeno" -type f)" ]
}

@test "journal append: directorio del dia como symlink -> rechazo" {
  make_journal_tree
  mkdir -p "$TMP_DIR/repo/output/agent-runs"
  ln -s "$TMP_DIR/ajeno" "$TMP_DIR/repo/output/agent-runs/$(date +%Y%m%d)"
  run bash "$TMP_DIR/repo/scripts/agent-journal.sh" append --actor a --action x
  [ "$status" -ne 0 ]
  [ -z "$(find "$TMP_DIR/ajeno" -type f)" ]
}

@test "journal append: ruta normal sigue funcionando" {
  make_journal_tree
  run bash "$TMP_DIR/repo/scripts/agent-journal.sh" append --actor a --action x
  [ "$status" -eq 0 ]
  [ -s "$TMP_DIR/repo/output/agent-runs/$(date +%Y%m%d)/journal.jsonl" ]
}
