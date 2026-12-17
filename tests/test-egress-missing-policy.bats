#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WORK=$(mktemp -d)
  export PROJECT_ROOT="$WORK"
}

teardown() { rm -rf "$WORK"; }

@test "missing policy denies a normally allowed domain without creating a policy" {
  run bash "$REPO_ROOT/scripts/egress-gate.sh" check github.com
  [ "$status" -eq 1 ]
  [ ! -e "$WORK/engagements/default/egress.yaml" ]
}

@test "explicit missing policy is not created" {
  export EGRESS_ALLOWLIST="$WORK/custom/egress.yaml"
  run bash "$REPO_ROOT/scripts/egress-gate.sh" check github.com
  [ "$status" -eq 1 ]
  [ ! -e "$EGRESS_ALLOWLIST" ]
}
