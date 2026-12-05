#!/usr/bin/env bats
# BATS tests for scripts/ci-failure-tracker.sh
# SPEC: SE-012 Signal/Noise Reduction — Module 2 (CI Failure Tracker)
# Quality gate: SPEC-055 (audit score ≥80)
# Ref: docs/propuestas/savia-enterprise/SPEC-SE-012-signal-noise-reduction.md

SCRIPT="scripts/ci-failure-tracker.sh"

setup() {
  export TMPDIR="${BATS_TEST_TMPDIR:-/tmp}"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/proj"
  mkdir -p "$CLAUDE_PROJECT_DIR/output" "$CLAUDE_PROJECT_DIR/scripts"
  cp "$BATS_TEST_DIRNAME/../$SCRIPT" "$CLAUDE_PROJECT_DIR/scripts/"
  chmod +x "$CLAUDE_PROJECT_DIR/scripts/$(basename "$SCRIPT")"
  cd "$CLAUDE_PROJECT_DIR"
}

teardown() {
  cd /
  rm -rf "$CLAUDE_PROJECT_DIR"
}

# Helper: write N records to the log with given conclusion
_seed_log() {
  local count="$1" conclusion="$2" check="${3:-BATS Hook Tests}"
  local ts
  ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  for ((i=0; i<count; i++)); do
    printf '{"ts":"%s","pr":517,"branch":"test","workflow":"CI","check":"%s","conclusion":"%s","job_url":"-"}\n' \
      "$ts" "$check" "$conclusion" >> output/ci-runs.jsonl
  done
}

# ── Structure and safety ────────────────────────────────────────────────────

@test "script exists and is executable" {
  [[ -x "scripts/ci-failure-tracker.sh" ]]
}

@test "script uses set -uo pipefail" {
  head -40 scripts/ci-failure-tracker.sh | grep -q "set -uo pipefail"
}

@test "script shows usage with no args" {
  run bash scripts/ci-failure-tracker.sh
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"usage:"* ]]
}

@test "script rejects unknown command" {
  run bash scripts/ci-failure-tracker.sh bogus
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"unknown command"* ]]
}

# ── health with empty or missing log ───────────────────────────────────────

@test "health handles missing log file gracefully" {
  run bash scripts/ci-failure-tracker.sh health
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"No log yet"* ]]
}

@test "health handles empty log with zero records in window" {
  touch output/ci-runs.jsonl
  run bash scripts/ci-failure-tracker.sh health
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"No records"* ]]
}

# ── health with seeded data ────────────────────────────────────────────────

@test "health computes 0% failure rate when all success" {
  _seed_log 5 "SUCCESS"
  run bash scripts/ci-failure-tracker.sh health
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Total records ..... 5"* ]]
  [[ "$output" == *"Failures .......... 0 (0%)"* ]]
}

@test "health computes 100% failure rate when all failures" {
  _seed_log 4 "FAILURE"
  run bash scripts/ci-failure-tracker.sh health
  [[ "$output" == *"Failures .......... 4 (100%)"* ]]
}

@test "health computes mixed failure rate correctly" {
  _seed_log 3 "SUCCESS"
  _seed_log 1 "FAILURE"
  run bash scripts/ci-failure-tracker.sh health
  [[ "$output" == *"Total records ..... 4"* ]]
  [[ "$output" == *"Failures .......... 1 (25%)"* ]]
}

@test "health groups by check name with per-check rates" {
  _seed_log 2 "FAILURE" "BATS Hook Tests"
  _seed_log 2 "SUCCESS" "Lint Markdown"
  run bash scripts/ci-failure-tracker.sh health
  [[ "$output" == *"BATS Hook Tests"* ]]
  [[ "$output" == *"Lint Markdown"* ]]
  [[ "$output" == *"100%"* ]]
  [[ "$output" == *"0%"* ]]
}

# ── top command ────────────────────────────────────────────────────────────

@test "top lists recurring failures in descending order" {
  _seed_log 3 "FAILURE" "BATS Hook Tests"
  _seed_log 1 "FAILURE" "Lint Markdown"
  run bash scripts/ci-failure-tracker.sh top
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"BATS Hook Tests"* ]]
  [[ "$output" == *"3×"* ]] || [[ "$output" == *"  3 BATS"* ]]
}

@test "top handles missing log gracefully" {
  run bash scripts/ci-failure-tracker.sh top
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"No log"* ]]
}

# ── record command: input validation ───────────────────────────────────────

@test "record requires pr argument" {
  run bash scripts/ci-failure-tracker.sh record
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"usage:"* ]]
}

# ── Robustness: malformed JSON in log ──────────────────────────────────────

@test "health tolerates malformed line without crashing" {
  _seed_log 2 "SUCCESS"
  echo 'not valid json' >> output/ci-runs.jsonl
  _seed_log 1 "FAILURE"
  run bash scripts/ci-failure-tracker.sh health
  # jq will error on the malformed line but we should still get output
  [[ "$status" -eq 0 ]] || [[ "$status" -eq 5 ]]
}

# ── Log path and append-only behavior ──────────────────────────────────────

@test "log file created in output/ci-runs.jsonl" {
  _seed_log 1 "SUCCESS"
  [[ -f "output/ci-runs.jsonl" ]]
}

# ── Informe de rojo: evidencia por job (gh simulado, sin red) ──────────────

FIX_DIR="$BATS_TEST_DIRNAME/fixtures/ci-failure-tracker"

# gh falso: `pr view` sirve el JSON elegido; `run view --job N` sirve log-N.txt
# o falla como un log caducado.
_fake_gh() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "pr view") cat "$FAKE_GH_PR" ;;
  "run view")
    job=""
    for ((i=1; i<=$#; i++)); do
      if [[ "${!i}" == "--job" ]]; then j=$((i+1)); job="${!j}"; fi
    done
    f="$FAKE_GH_FIX/log-$job.txt"
    if [[ -f "$f" ]]; then cat "$f"
    elif [[ -e "$FAKE_GH_FIX/vacio-$job" ]]; then exit 0   # gh 2.46: rc=0 y sin salida
    else echo "log expired" >&2; exit 1; fi ;;
  "api "*)
    job=$(sed -E 's#.*/actions/jobs/([0-9]+)/logs#\1#' <<< "$2")
    f="$FAKE_GH_FIX/api-$job.txt"
    if [[ -f "$f" ]]; then cat "$f"; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi ;;
  *) exit 2 ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export FAKE_GH_FIX="$FIX_DIR"
}

_record() {
  _fake_gh
  FAKE_GH_PR="$FIX_DIR/$1.json" run bash scripts/ci-failure-tracker.sh record "$2"
}

@test "record BATS rojo guarda sha, run, job, paso, primera asercion y reproduccion" {
  _record pr-bats-rojo 900
  [[ "$status" -eq 0 ]]
  [[ "$(wc -l < output/ci-failures.jsonl)" -eq 1 ]]
  run jq -r '[.sha,.run_id,.job,.paso,.evidencia,.url] | @tsv' output/ci-failures.jsonl
  [[ "$output" == $'abc123def4567890abc123def4567890abc12345\t111\tBATS Tests\tRun bats\tpresente\thttps://github.com/ejemplo/repo/actions/runs/111' ]]
}

@test "record BATS: la asercion es la primera not ok con su bloque in test file" {
  _record pr-bats-rojo 900
  run jq -r '.asercion' output/ci-failures.jsonl
  [[ "$output" == *"not ok 2 el parser rechaza (entrada) vacía"* ]]
  [[ "$output" == *"(in test file tests/test-foo.bats, line 42)"* ]]
  [[ "$output" != *"segundo fallo"* ]]
}

@test "record BATS: la reproduccion lleva el entorno del paso sin secretos" {
  _record pr-bats-rojo 900
  run jq -r '.reproduccion' output/ci-failures.jsonl
  [[ "$output" == "SAVIA_REQUIRE_TS=1 CI=true bats tests/test-foo.bats -f 'el parser rechaza \(entrada\) vacía'" ]]
  [[ "$output" != *"GITHUB_TOKEN"* ]]
}

@test "record rojo sin log: evidencia ausente con motivo, sin inventar" {
  _record pr-sin-log 901
  [[ "$status" -eq 0 ]]
  run jq -r '[.evidencia,.asercion,.reproduccion,.run_id,.job,.sha] | @tsv' output/ci-failures.jsonl
  [[ "$output" == $'ausente\t\t\t333\tSuite lenta\tfedcba9876543210fedcba9876543210fedcba98' ]]
  run jq -r '.motivo' output/ci-failures.jsonl
  [[ -n "$output" && "$output" != "null" ]]
}

@test "record: --log-failed vacio con rc=0 recurre a la API de logs del job" {
  _record pr-api-log 905
  [[ "$status" -eq 0 ]]
  run jq -r '[.evidencia,.paso,.job_id] | @tsv' output/ci-failures.jsonl
  [[ "$output" == $'presente\tRun python3 -m unittest tests/python/test_dome_guard.py\t555' ]]
  run jq -r '.asercion' output/ci-failures.jsonl
  [[ "$output" == *"FAIL: test_every_shared_case"* ]]
  [[ "$output" == *"AssertionError"* ]]
}

@test "record API: la asercion no es el eco del script del paso (P2-3)" {
  _record pr-api-log 905
  run jq -r '.asercion' output/ci-failures.jsonl
  [[ "$output" == "FAIL: test_every_shared_case"* ]]
  [[ "$output" != *"pipefail"* ]]
  [[ "$output" != *"shell:"* ]]
}

@test "record API: la reproduccion indica manual y no filtra secretos" {
  _record pr-api-log 905
  run jq -r '.reproduccion' output/ci-failures.jsonl
  [[ "$output" == "sin orden automática"* ]]
  [[ "$output" != *"GITHUB_TOKEN"* ]]
}

# Log de job completo (formato API): checkout con grupos anidados y ramas con «fail»
# en el nombre, un paso verde ruidoso y el paso rojo (r2 P1-1).
@test "record API log completo: el paso es el Run que contiene el ##[error] (r2 P1-1)" {
  _record pr-api-completo 910
  [[ "$status" -eq 0 ]]
  run jq -r '[.evidencia,.paso] | @tsv' output/ci-failures.jsonl
  [[ "$output" == $'presente\tRun bash scripts/ci-extended-checks.sh' ]]
}

@test "record API log completo: la asercion sale del paso rojo, no del checkout ni del paso verde (r2 P1-1)" {
  _record pr-api-completo 910
  run jq -r '.asercion' output/ci-failures.jsonl
  [[ "$output" == *"❌ Contexto fijo (versioned): FAIL: versionado 3335 tokens > baseline 3334"* ]]
  [[ "$output" != *"new branch"* ]]
  [[ "$output" != *"threshold 80"* ]]
  [[ "$output" != *"Broken pipe"* ]]
}

@test "record API log completo: la reproduccion nombra el paso rojo (r2 P1-1)" {
  _record pr-api-completo 910
  run jq -r '.reproduccion' output/ci-failures.jsonl
  [[ "$output" == *"Run bash scripts/ci-extended-checks.sh"* ]]
  [[ "$output" != *"Fetching the repository"* ]]
}

@test "record: pipefail con check verde no cuenta como asercion fallida (r2 P2-1)" {
  _record pr-api-completo 910
  run jq -r '.asercion' output/ci-failures.jsonl
  [[ "$output" != *"✅"* ]]
  [[ "$output" != *"pipefail"* ]]
  [[ "$(head -n1 <<< "$output")" == "❌ Contexto fijo (versioned)"* ]]
}

@test "record API sin ##[error]: evidencia parcial con motivo, sin inventar paso rojo (r2 P1-1)" {
  _record pr-api-sin-error 911
  [[ "$status" -eq 0 ]]
  run jq -r '.evidencia' output/ci-failures.jsonl
  [[ "$output" == "parcial" ]]
  run jq -r '.motivo' output/ci-failures.jsonl
  [[ "$output" == *"##[error]"* ]]
}

@test "record reintenta un registro parcial del mismo sha y job (r2 P2-2)" {
  printf '%s\n' '{"ts":"2026-12-04T09:00:00Z","pr":910,"branch":"agent/ejemplo","sha":"4444444444444444444444444444444444444444","run_id":"777","job_id":"778","url":"u","job_url":"j","job":"Extended checks","workflow":"CI","paso":"(sin paso)","asercion":"x","reproduccion":"r","evidencia":"parcial","motivo":"m"}' > output/ci-failures.jsonl
  _record pr-api-completo 910
  [[ "$(wc -l < output/ci-failures.jsonl)" -eq 2 ]]
  run jq -r 'select(.evidencia == "presente") | .paso' output/ci-failures.jsonl
  [[ "$output" == "Run bash scripts/ci-extended-checks.sh" ]]
  run bash scripts/ci-failure-tracker.sh last 910
  [[ "$output" == *"Evidencia: presente"* ]]
  [[ "$output" != *"Evidencia: parcial"* ]]
}

@test "record no reintenta un registro presente (r2 P2-2)" {
  _record pr-api-completo 910
  _record pr-api-completo 910
  [[ "$(wc -l < output/ci-failures.jsonl)" -eq 1 ]]
}

@test "record: si fallan las dos vias el motivo dice cual fallo" {
  _record pr-ambas-vias 906
  run jq -r '[.evidencia,.motivo] | @tsv' output/ci-failures.jsonl
  [[ "$output" == ausente$'\t'* ]]
  [[ "$output" == *"log-failed"* ]]
  [[ "$output" == *"API"* ]]
  [[ "$output" == *"404"* ]]
}

@test "record run cancelado no registra rojo" {
  _record pr-cancelado 902
  [[ "$status" -eq 0 ]]
  [[ ! -s output/ci-failures.jsonl ]]
  [[ "$output" == *"0 rojos"* ]]
}

@test "record run verde no registra rojo" {
  _record pr-verde 903
  [[ "$status" -eq 0 ]]
  [[ ! -s output/ci-failures.jsonl ]]
  [[ "$(wc -l < output/ci-runs.jsonl)" -eq 2 ]]
}

@test "record rojo no BATS: primeras lineas de error del paso y aviso de reproduccion manual" {
  _record pr-otro-rojo 904
  run jq -r '[.paso,.evidencia] | @tsv' output/ci-failures.jsonl
  [[ "$output" == $'Build\tpresente' ]]
  run jq -r '.asercion' output/ci-failures.jsonl
  [[ "$output" == *"src/a.c:10: error: tipo desconocido"* ]]
  run jq -r '.reproduccion' output/ci-failures.jsonl
  [[ "$output" == "sin orden automática"* ]]
}

@test "record repetido no duplica un rojo con evidencia" {
  _record pr-bats-rojo 900
  _record pr-bats-rojo 900
  [[ "$(wc -l < output/ci-failures.jsonl)" -eq 1 ]]
}

@test "last muestra sha, job, paso, asercion, enlace y reproduccion" {
  _record pr-bats-rojo 900
  run bash scripts/ci-failure-tracker.sh last 900
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"abc123def4567890abc123def4567890abc12345"* ]]
  [[ "$output" == *"BATS Tests"* ]]
  [[ "$output" == *"Run bats"* ]]
  [[ "$output" == *"not ok 2 el parser rechaza"* ]]
  [[ "$output" == *"/actions/runs/111"* ]]
  [[ "$output" == *"bats tests/test-foo.bats -f"* ]]
}

@test "last deja constancia explicita cuando falta evidencia" {
  _record pr-sin-log 901
  run bash scripts/ci-failure-tracker.sh last 901
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"AUSENTE"* ]]
  [[ "$output" == *"log expired"* ]]
}

@test "last sin rojos registrados lo dice" {
  _record pr-verde 903
  run bash scripts/ci-failure-tracker.sh last 903
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Sin rojos registrados"* ]]
}

@test "last: varios rojos sin job_id se muestran todos (P2-2)" {
  _record pr-sin-url 907
  run bash scripts/ci-failure-tracker.sh last 907
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Job rojo: Externo A"* ]]
  [[ "$output" == *"Job rojo: Externo B"* ]]
}

@test "last: avisa si hay registros posteriores en verde (P2-1)" {
  _record pr-bats-rojo 900
  _record pr-verde 900
  run bash scripts/ci-failure-tracker.sh last 900
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"AVISO"* ]]
  [[ "$output" == *"1111111111111111111111111111111111111111"* ]]
}

@test "last: sin registros posteriores no avisa (P2-1)" {
  _record pr-bats-rojo 900
  run bash scripts/ci-failure-tracker.sh last 900
  [[ "$output" != *"AVISO"* ]]
}

@test "last rechaza un pr no numerico (P2-4)" {
  run bash scripts/ci-failure-tracker.sh last abc
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"numérico"* ]]
}

@test "record cuenta rojos registrados, no rojos con evidencia (P2-4)" {
  _record pr-sin-log 901
  [[ "$output" == *"1 rojos registrados"* ]]
  [[ "$output" != *"con evidencia"* ]]
}

@test "last requiere pr" {
  run bash scripts/ci-failure-tracker.sh last
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"usage:"* ]]
}

@test "multiple health calls do not modify the log" {
  _seed_log 3 "SUCCESS"
  local before
  before=$(md5sum output/ci-runs.jsonl | cut -d' ' -f1)
  bash scripts/ci-failure-tracker.sh health >/dev/null 2>&1 || true
  bash scripts/ci-failure-tracker.sh top    >/dev/null 2>&1 || true
  local after
  after=$(md5sum output/ci-runs.jsonl | cut -d' ' -f1)
  [[ "$before" == "$after" ]]
}
