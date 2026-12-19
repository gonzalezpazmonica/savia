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
