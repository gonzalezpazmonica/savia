#!/usr/bin/env bats
# Auditoria externa de Codex sobre eval-workspace (2026-12-15): eval-workspace.sh,
# eval-agent.sh, eval-lint.sh y eval-improvement-suggest.sh. La parte de
# eval-coverage-matrix.py esta en test-eval-coverage-behavior.bats.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TMP=$(mktemp -d)
}

teardown() {
  # directorio temporal propio del test
  find "$TMP" -mindepth 1 -delete 2>/dev/null
  rmdir "$TMP" 2>/dev/null || true
}

# ── eval-workspace.sh: el resultado de la suite mock manda ────────────

suite_case() { # $1 = salida de la suite falsa, $2 = codigo de salida
  mkdir -p "$TMP/ws/scripts"
  printf '#!/bin/bash\nprintf "%%b\\n" "%s"\nexit %s\n' "$1" "$2" > "$TMP/ws/scripts/test-workspace.sh"
  ( cd "$TMP/ws" && bash "$REPO_ROOT/scripts/eval-workspace.sh" >"$TMP/out.txt" 2>&1 ) || true
}

@test "P1 eval-workspace: suite con '0 passed, 1 failed' no es PASS" {
  suite_case "0 passed, 1 failed" 1
  ! grep -q "PASS: Test suite mock" "$TMP/out.txt"
  grep -q "FAIL: Test suite mock" "$TMP/out.txt"
}

@test "P1 eval-workspace: suite con passed pero exit distinto de 0 no es PASS" {
  suite_case "5 passed, 0 failed" 1
  ! grep -q "PASS: Test suite mock" "$TMP/out.txt"
}

@test "P1 eval-workspace: suite sin resumen valido no es PASS" {
  suite_case "todo bien, passed" 0
  ! grep -q "PASS: Test suite mock" "$TMP/out.txt"
}

@test "P1 eval-workspace: suite con 5 passed, 0 failed y exit 0 es PASS" {
  suite_case "5 passed, 0 failed" 0
  grep -q "PASS: Test suite mock: 5 passed, 0 failed" "$TMP/out.txt"
}

@test "P1 eval-workspace: formato real 'Passed: N / Failed: M' con Failed > 0 no es PASS" {
  suite_case "  Passed:   99\n  Failed:   2" 1
  ! grep -q "PASS: Test suite mock" "$TMP/out.txt"
}

@test "P1 eval-workspace: formato real 'Passed: N / Failed: 0' y exit 0 es PASS" {
  suite_case "  Passed:   99\n  Failed:   0" 0
  grep -q "PASS: Test suite mock: 99 passed, 0 failed" "$TMP/out.txt"
}

# ── eval-agent.sh ─────────────────────────────────────────────────────

agent_root() {
  A="$TMP/agent"
  mkdir -p "$A/scripts" "$A/tests/evals/demo"
  cp "$REPO_ROOT/scripts/eval-agent.sh" "$A/scripts/"
  printf 'x' > "$A/tests/evals/demo/input-1.txt"
}

@test "P2 eval-agent: nombre con ../ se rechaza y no escribe fuera de output/evals" {
  agent_root
  mkdir -p "$A/tests/escape"
  printf 'x' > "$A/tests/escape/input-1.txt"
  run bash -c "cd '$A' && bash scripts/eval-agent.sh ../escape"
  [ "$status" -ne 0 ]
  [ ! -e "$A/output/escape" ]
}

@test "P2 eval-agent: nombre con barra o absoluto se rechaza" {
  agent_root
  run bash -c "cd '$A' && bash scripts/eval-agent.sh demo/../demo"
  [ "$status" -ne 0 ]
  run bash -c "cd '$A' && bash scripts/eval-agent.sh /tmp"
  [ "$status" -ne 0 ]
}

@test "P2 eval-agent: la plantilla no declara casos evaluados" {
  agent_root
  run bash -c "cd '$A' && bash scripts/eval-agent.sh demo"
  [ "$status" -eq 0 ]
  f=$(find "$A/output/evals/demo" -name '*.yaml' | head -1)
  [ -n "$f" ]
  ! grep -q '^pairs_evaluated:' "$f"
  grep -q '^pairs_available: 1' "$f"
  grep -q '^pairs_evaluated: 0' "$f" || ! grep -q 'pairs_evaluated' "$f"
  [[ "$output" == *"NOT EVALUATED"* ]]
}

# ── eval-lint.sh: esquema completo ────────────────────────────────────

lint_dir() { # $1 = linea JSON de un caso
  mkdir -p "$TMP/ev/code-review-court"
  : > "$TMP/ev/code-review-court/cases.jsonl"
  for i in 1 2 3 4 5; do printf '%s\n' "$1" >> "$TMP/ev/code-review-court/cases.jsonl"; done
}

GOOD='{"id":"c","input":"i","expected":"e","should_trigger":["security-judge"],"should_not_trigger":[{"case":"a","route_to":"none"},{"case":"b","route_to":"none"},{"case":"c","route_to":"none"},{"case":"d","route_to":"none"}],"capabilities":[{"name":"n","must_include":"m"}]}'

@test "P2 eval-lint: id, input y expected numericos fallan" {
  lint_dir '{"id":1,"input":2,"expected":3,"should_trigger":["security-judge"],"should_not_trigger":[{"case":"a","route_to":"none"},{"case":"b","route_to":"none"},{"case":"c","route_to":"none"},{"case":"d","route_to":"none"}],"capabilities":[{"name":"n","must_include":"m"}]}'
  run bash "$REPO_ROOT/scripts/eval-lint.sh" --check "$TMP/ev"
  [ "$status" -eq 1 ]
}

@test "P2 eval-lint: propiedad extra (additionalProperties) falla" {
  lint_dir "${GOOD%\}},\"extra\":true}"
  run bash "$REPO_ROOT/scripts/eval-lint.sh" --check "$TMP/ev"
  [ "$status" -eq 1 ]
}

@test "P2 eval-lint: capabilities mal tipadas fallan" {
  lint_dir '{"id":"c","input":"i","expected":"e","should_trigger":["security-judge"],"should_not_trigger":[{"case":"a","route_to":"none"},{"case":"b","route_to":"none"},{"case":"c","route_to":"none"},{"case":"d","route_to":"none"}],"capabilities":"no-es-lista"}'
  run bash "$REPO_ROOT/scripts/eval-lint.sh" --check "$TMP/ev"
  [ "$status" -eq 1 ]
}

@test "P2 eval-lint: caso valido sigue en PASS" {
  lint_dir "$GOOD"
  run bash "$REPO_ROOT/scripts/eval-lint.sh" --check "$TMP/ev"
  [ "$status" -eq 0 ]
}

# ── eval-improvement-suggest.sh: errores de uso no son exito ──────────

@test "P2 suggest: --threshold no entero sale distinto de 0" {
  run env PROJECT_ROOT="$TMP" bash "$REPO_ROOT/scripts/eval-improvement-suggest.sh" --threshold invalid --dry-run
  [ "$status" -ne 0 ]
}

@test "P2 suggest: opcion desconocida sale distinto de 0" {
  run env PROJECT_ROOT="$TMP" bash "$REPO_ROOT/scripts/eval-improvement-suggest.sh" --nope
  [ "$status" -ne 0 ]
}

@test "P2 suggest: --report sin valor sale distinto de 0" {
  run env PROJECT_ROOT="$TMP" bash "$REPO_ROOT/scripts/eval-improvement-suggest.sh" --report
  [ "$status" -ne 0 ]
}

@test "P2 suggest: --report apuntando a un fichero inexistente sale distinto de 0" {
  run env PROJECT_ROOT="$TMP" bash "$REPO_ROOT/scripts/eval-improvement-suggest.sh" --report "$TMP/no-existe.md"
  [ "$status" -ne 0 ]
}

@test "P2 suggest: sin reportes y sin argumentos invalidos sigue en 0" {
  mkdir -p "$TMP/output"
  run env PROJECT_ROOT="$TMP" bash "$REPO_ROOT/scripts/eval-improvement-suggest.sh" --dry-run
  [ "$status" -eq 0 ]
}

@test "P2 eval-lint: sin jsonschema falla cerrado (no degrada a presencia textual)" {
  lint_dir "$GOOD"
  mkdir -p "$TMP/stub"
  printf 'raise ImportError("sin jsonschema")\n' > "$TMP/stub/jsonschema.py"
  run env PYTHONPATH="$TMP/stub" bash "$REPO_ROOT/scripts/eval-lint.sh" --check "$TMP/ev"
  [ "$status" -eq 1 ]
  [[ "$output" == *"jsonschema ausente"* ]]
}
