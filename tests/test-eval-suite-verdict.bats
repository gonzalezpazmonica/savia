#!/usr/bin/env bats
# Auditoría externa 2026-12-11 (P2): la suite mock de eval-workspace.sh figuraba
# aprobada con fallos (|| true + grep de "passed"). El veredicto exige exit real 0
# y contadores Passed/Failed con Failed == 0.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  V="$REPO_ROOT/scripts/eval-suite-verdict.sh"
}

verdict() { # <exit> <salida>
  printf '%b' "$2" | bash "$V" "$1"
}

@test "Failed > 0 con exit 0 → FAIL" {
  run verdict 0 'Passed: 0\nFailed: 2\n'
  [ "$status" -eq 1 ]
  [[ "$output" == *FAIL* ]]
}

@test "exit real distinto de 0 → FAIL aunque Failed sea 0" {
  run verdict 1 'Passed: 5\nFailed: 0\n'
  [ "$status" -eq 1 ]
}

@test "sin contadores → FAIL (no se acepta cualquier «passed»)" {
  run verdict 0 'all tests passed\n'
  [ "$status" -eq 1 ]
}

@test "Passed 5 Failed 0 exit 0 → PASS con contadores" {
  run verdict 0 'Passed: 5\nFailed: 0\n'
  [ "$status" -eq 0 ]
  [[ "$output" == *"5 passed, 0 failed"* ]]
}

@test "contadores con códigos ANSI se parsean" {
  run verdict 0 '  \033[0;32mPassed:\033[0m   7\n  \033[0;31mFailed:\033[0m   0\n'
  [ "$status" -eq 0 ]
  [[ "$output" == *"7 passed"* ]]
}

@test "eval-workspace.sh no oculta el exit de la suite ni usa el grep laxo" {
  if grep -q -- '--mock 2>&1 || true' "$REPO_ROOT/scripts/eval-workspace.sh"; then false; fi
  if grep -q 'PASA.*passed.*All' "$REPO_ROOT/scripts/eval-workspace.sh"; then false; fi
  grep -q 'eval-suite-verdict.sh' "$REPO_ROOT/scripts/eval-workspace.sh"
}
