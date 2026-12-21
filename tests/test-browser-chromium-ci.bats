#!/usr/bin/env bats

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WORKFLOW="${CI_WORKFLOW_FILE:-$ROOT/.github/workflows/ci.yml}"
}

@test "el job de Chromium usa el ejecutor estricto y el job general lo excluye" {
  run python3 - "$WORKFLOW" <<'PY'
import sys, yaml
with open(sys.argv[1]) as stream:
    jobs = yaml.safe_load(stream)['jobs']
steps = jobs['browser-chromium']['steps']
assert any('scripts/ci-run-suites.sh tests/test-browser-daemon-chromium.bats' in step.get('run', '') for step in steps)
assert any('suite" != tests/test-browser-daemon-chromium.bats' in step.get('run', '') for step in jobs['bats-tests']['steps'])
PY
  [ "$status" -eq 0 ]
}

@test "sin runtime de navegador la suite falla sin saltar" {
  run env NAV_GUARD_PYTHON=/bin/false bash "$ROOT/scripts/ci-run-suites.sh" "$ROOT/tests/test-browser-daemon-chromium.bats"
  [ "$status" -ne 0 ]
  [[ "$output" != *'# skip'* ]]
}

@test "run-all.sh (camino FULL del job BATS) no ejecuta la suite de Chromium" {
  shim="$BATS_TEST_TMPDIR/shim"; mkdir -p "$shim"
  printf '#!/bin/sh\necho "$@" >> "%s/llamadas"\nexit 0\n' "$BATS_TEST_TMPDIR" > "$shim/bats"
  chmod +x "$shim/bats"
  run env PATH="$shim:$PATH" bash "$ROOT/tests/run-all.sh" --filter test-browser-daemon
  [ -f "$BATS_TEST_TMPDIR/llamadas" ]
  run grep -c 'test-browser-daemon-chromium.bats' "$BATS_TEST_TMPDIR/llamadas"
  [ "$output" = "0" ]
}

@test "la sombra en FULL no asigna la suite de Chromium a ningún grupo" {
  run bash "$ROOT/scripts/ci-bats-sombra-grupo.sh" --plan 3 FULL
  [ "$status" -eq 0 ]
  [[ "$output" == *'SOMBRA-PLAN '* ]]
  [[ "$output" != *'test-browser-daemon-chromium.bats'* ]]
}
