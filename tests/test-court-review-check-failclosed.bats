#!/usr/bin/env bats
# court-review.sh check: un git diff fallido no es «cero LOC».

SCRIPT="$BATS_TEST_DIRNAME/../scripts/court-review.sh"

@test "check sin origin/main falla cerrado (no PASS: 0 LOC)" {
  d="$BATS_TEST_TMPDIR/repo"; mkdir -p "$d"
  git -C "$d" init -q
  git -C "$d" -c user.email=a@b -c user.name=t commit -q --allow-empty -m x
  run bash -c "cd '$d' && bash '$SCRIPT' check"
  [ "$status" -ne 0 ]
  [[ "$output" != *"PASS"* ]]
}
