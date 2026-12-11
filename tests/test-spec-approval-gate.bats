#!/usr/bin/env bats
# BATS tests for scripts/spec-approval-gate.sh (SE-051 Slice 1).
# Ref: SE-051, Rule #8 autonomous-safety
SCRIPT="scripts/spec-approval-gate.sh"

setup() {
  export TMPDIR="${BATS_TEST_TMPDIR:-/tmp}"
  cd "$BATS_TEST_DIRNAME/.."
}
teardown() { cd /; }

@test "exists + executable" { [[ -x "$SCRIPT" ]]; }
@test "uses set -uo pipefail" { run grep -cE '^set -[uo]+ pipefail' "$SCRIPT"; [[ "$output" -ge 1 ]]; }
@test "passes bash -n" { run bash -n "$SCRIPT"; [ "$status" -eq 0 ]; }
@test "references SE-051" { run grep -c 'SE-051' "$SCRIPT"; [[ "$output" -ge 1 ]]; }
@test "references Rule #8" { run grep -c 'Rule #8' "$SCRIPT"; [[ "$output" -ge 1 ]]; }

@test "--help exits 0" {
  run bash "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"staged"* ]]
}

@test "rejects unknown arg" {
  run bash "$SCRIPT" --bogus
  [ "$status" -eq 2 ]
}

@test "default mode scans full workspace" {
  run bash "$SCRIPT"
  [[ "$status" -eq 0 || "$status" -eq 1 ]]
  [[ "$output" == *"VERDICT"* ]]
}

@test "output reports files scanned" {
  run bash "$SCRIPT"
  [[ "$output" == *"Files scanned:"* ]]
}

@test "output reports violations count" {
  run bash "$SCRIPT"
  [[ "$output" == *"Violations:"* ]]
}

@test "--json produces valid JSON" {
  run bash -c 'bash scripts/spec-approval-gate.sh --json | python3 -c "
import json, sys
d = json.load(sys.stdin)
for k in [\"verdict\",\"total_files\",\"with_spec_link\",\"violations\",\"mode\",\"violation_list\"]:
    assert k in d
print(\"ok\")
"'
  [[ "$output" == *"ok"* ]]
}

@test "--json verdict is PASS or FAIL" {
  run bash "$SCRIPT" --json
  [[ "$output" == *'"verdict":"PASS"'* || "$output" == *'"verdict":"FAIL"'* ]]
}

@test "--staged mode accepts empty diff" {
  run bash "$SCRIPT" --staged
  [[ "$status" -eq 0 || "$status" -eq 1 ]]
}

@test "--against branch mode works" {
  run bash "$SCRIPT" --against HEAD
  [[ "$status" -eq 0 || "$status" -eq 1 ]]
}

@test "--allow-spec bypasses a specific spec" {
  # Even if a script links to PROPOSED spec, --allow-spec should skip it
  run bash "$SCRIPT" --allow-spec SPEC-123 --json
  [[ "$status" -eq 0 || "$status" -eq 1 ]]
}

@test "violation_list is an array" {
  run bash -c 'bash scripts/spec-approval-gate.sh --json | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert isinstance(d[\"violation_list\"], list)
print(\"ok\")
"'
  [[ "$output" == *"ok"* ]]
}

@test "total_files > 0" {
  run bash -c 'bash scripts/spec-approval-gate.sh --json | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d[\"total_files\"] > 0
print(\"ok\")
"'
  [[ "$output" == *"ok"* ]]
}

# ── Approval status recognition ────────────────────────────────────

# Fixture helper: staged script citing SE-999 whose spec has the given status.
make_status_repo() {
  local repo="$1" st="$2"
  mkdir -p "$repo/scripts" "$repo/docs/specs"
  cp "$SCRIPT" scripts/spec-resolve.sh "$repo/scripts/"
  printf '# Ref: SE-999\n' > "$repo/scripts/fixture.sh"
  printf '%s\n' '---' "status: $st" '---' '# SE-999' > "$repo/docs/specs/SE-999-x.md"
  git -C "$repo" init -q
  git -C "$repo" add scripts/fixture.sh
}

@test "gate passes only for APPROVED/IMPLEMENTING/IMPLEMENTED specs" {
  local st
  for st in APPROVED IMPLEMENTING IMPLEMENTED; do
    make_status_repo "$BATS_TEST_TMPDIR/ok-$st" "$st"
    run bash "$BATS_TEST_TMPDIR/ok-$st/scripts/spec-approval-gate.sh" --staged
    [ "$status" -eq 0 ]
    [[ "$output" == *"VERDICT: PASS"* ]]
  done
}

@test "gate denies non-approved and non-canonical statuses" {
  local st
  for st in PROPOSED IDEA DEFERRED REJECTED ACCEPTED DONE Done IN_PROGRESS; do
    make_status_repo "$BATS_TEST_TMPDIR/ko-$st" "$st"
    run bash "$BATS_TEST_TMPDIR/ko-$st/scripts/spec-approval-gate.sh" --staged
    [ "$status" -eq 1 ]
    [[ "$output" == *"VERDICT: FAIL"* ]]
  done
}

@test "staged gate fails closed when git diff cannot enumerate files" {
  local repo="$BATS_TEST_TMPDIR/repo-no-git"
  mkdir -p "$repo/scripts"
  cp "$SCRIPT" scripts/spec-resolve.sh "$repo/scripts/"
  run bash "$repo/scripts/spec-approval-gate.sh" --staged
  [ "$status" -ne 0 ]
  [[ "$output" != *"VERDICT: PASS"* ]]
}

@test "against gate fails closed on an unknown base ref" {
  local repo="$BATS_TEST_TMPDIR/repo-bad-ref"
  make_status_repo "$repo" APPROVED
  run bash "$repo/scripts/spec-approval-gate.sh" --against no-such-ref
  [ "$status" -ne 0 ]
  [[ "$output" != *"VERDICT: PASS"* ]]
}

@test "staged gate resolves an IMPLEMENTING spec from docs/specs" {
  local repo="$BATS_TEST_TMPDIR/repo-docs-specs"
  mkdir -p "$repo/scripts" "$repo/docs/specs"
  cp "$SCRIPT" scripts/spec-resolve.sh "$repo/scripts/"
  printf '# Ref: SE-999\n' > "$repo/scripts/fixture.sh"
  cat > "$repo/docs/specs/SE-999-contract.spec.md" <<'EOF'
---
status: IMPLEMENTING
---
# SE-999
EOF
  git -C "$repo" init -q
  git -C "$repo" add scripts/fixture.sh

  run bash "$repo/scripts/spec-approval-gate.sh" --staged

  [ "$status" -eq 0 ]
  [[ "$output" == *"VERDICT: PASS"* ]]
}

@test "staged gate fails closed when a spec ID is ambiguous" {
  local repo="$BATS_TEST_TMPDIR/repo-ambiguous-spec"
  mkdir -p "$repo/scripts" "$repo/docs/specs" "$repo/docs/propuestas"
  cp "$SCRIPT" scripts/spec-resolve.sh "$repo/scripts/"
  printf '# Ref: SE-999\n' > "$repo/scripts/fixture.sh"
  printf '%s\n' '---' 'status: APPROVED' '---' '# SE-999 A' > "$repo/docs/specs/SE-999-a.md"
  printf '%s\n' '---' 'status: APPROVED' '---' '# SE-999 B' > "$repo/docs/propuestas/SE-999-b.md"
  git -C "$repo" init -q
  git -C "$repo" add scripts/fixture.sh

  run bash "$repo/scripts/spec-approval-gate.sh" --staged

  [ "$status" -eq 1 ]
  [[ "$output" == *"status: AMBIGUOUS"* ]]
}

@test "staged gate accepts an exact approved spec path despite duplicate ID" {
  local repo="$BATS_TEST_TMPDIR/repo-exact-spec"
  mkdir -p "$repo/scripts" "$repo/docs/specs" "$repo/docs/propuestas"
  cp "$SCRIPT" scripts/spec-resolve.sh "$repo/scripts/"
  printf '# Ref: docs/specs/SE-999-approved.spec.md\n' > "$repo/scripts/fixture.sh"
  printf '%s\n' '---' 'status: IMPLEMENTED' '---' '# SE-999 A' > "$repo/docs/specs/SE-999-approved.spec.md"
  printf '%s\n' '---' 'status: PROPOSED' '---' '# SE-999 B' > "$repo/docs/propuestas/SE-999-proposed.md"
  git -C "$repo" init -q
  git -C "$repo" add scripts/fixture.sh

  run bash "$repo/scripts/spec-approval-gate.sh" --staged

  [ "$status" -eq 0 ]
  [[ "$output" == *"VERDICT: PASS"* ]]
}
# ── Isolation ────────────────────────────────────────────

@test "isolation: does not modify any file" {
  local h_before
  h_before=$(find scripts .claude/agents docs/propuestas -type f -exec md5sum {} + 2>/dev/null | sort | md5sum | awk '{print $1}')
  bash "$SCRIPT" >/dev/null 2>&1 || true
  local h_after
  h_after=$(find scripts .claude/agents docs/propuestas -type f -exec md5sum {} + 2>/dev/null | sort | md5sum | awk '{print $1}')
  [[ "$h_before" == "$h_after" ]]
}

@test "isolation: exit codes 0/1/2" {
  run bash "$SCRIPT"
  [[ "$status" -eq 0 || "$status" -eq 1 ]]
  run bash "$SCRIPT" --bogus
  [[ "$status" -eq 2 ]]
}
