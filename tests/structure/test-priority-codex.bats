#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  VALIDATOR="$REPO_ROOT/scripts/priority/validate-spec-frontmatter.sh"
  BACKFILL="$REPO_ROOT/scripts/priority/backfill-specs.py"
  export CASE_ROOT="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$CASE_ROOT/docs/propuestas" "$CASE_ROOT/output"
}

write_spec() {
  cat > "$1" <<'SPEC'
---
status: APPROVED
priority: P0
effort: M
---
Contenido
SPEC
}

@test "validator treats quoted, multiline and Python-looking frontmatter as data" {
  marker="$BATS_TEST_TMPDIR/python-executed"
  cat > "$CASE_ROOT/docs/propuestas/hostile.md" <<SPEC
---
status: APPROVED
value: "__import__('pathlib').Path('$marker').touch()"
urgency: 95
effort_score: 40
priority_score: 1
---
SPEC
  run env SPECS_DIR="$CASE_ROOT/docs/propuestas" bash "$VALIDATOR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL/non-numeric"* ]]
  [ ! -e "$marker" ]
}

@test "validator rejects triple quotes and embedded newlines without executing Python" {
  marker="$BATS_TEST_TMPDIR/triple-executed"
  cat > "$CASE_ROOT/docs/propuestas/triple.md" <<SPEC
---
status: APPROVED
value: """__import__('pathlib').Path('$marker').touch()
1"""
urgency: 95
effort_score: 40
priority_score: 1
---
SPEC
  run env SPECS_DIR="$CASE_ROOT/docs/propuestas" bash "$VALIDATOR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL/non-numeric"* ]]
  [ ! -e "$marker" ]
}

@test "backfill refuses a markdown symlink pointing outside its selected root" {
  outside="$BATS_TEST_TMPDIR/outside.md"
  write_spec "$outside"
  ln -s "$outside" "$CASE_ROOT/docs/propuestas/linked.md"
  run env PRIORITY_REPO_ROOT="$CASE_ROOT" python3 "$BACKFILL" --dir "$CASE_ROOT/docs/propuestas"
  [ "$status" -eq 1 ]
  [[ "$output" == *"symlink"* ]]
  ! grep -q '^needs-triage:' "$outside"
  ! grep -q '^value:' "$outside"
}

@test "backfill rejects a selected directory outside repo root" {
  outside="$BATS_TEST_TMPDIR/outside"
  mkdir -p "$outside"
  run env PRIORITY_REPO_ROOT="$CASE_ROOT" python3 "$BACKFILL" --dir "$outside"
  [ "$status" -eq 1 ]
  [[ "$output" == *"resolves outside the repo root"* ]]
}

@test "validate mode fails on partial priority metadata" {
  cat > "$CASE_ROOT/docs/propuestas/partial.md" <<'SPEC'
---
status: APPROVED
value: 90
urgency: 95
---
Spec parcial
SPEC
  run env PRIORITY_REPO_ROOT="$CASE_ROOT" python3 "$BACKFILL" --validate --dir "$CASE_ROOT/docs/propuestas"
  [ "$status" -eq 1 ]
  [[ "$output" == *"VALIDATION FAILED"* ]]
}

@test "failed backfill write preserves original file instead of partial metadata" {
  cat > "$CASE_ROOT/docs/propuestas/unmapped.md" <<'SPEC'
---
status: APPROVED
---
SPEC
  python3 -c 'from pathlib import Path; import sys; p=Path(sys.argv[1]); p.write_text(p.read_text() + "x" * 131072)' "$CASE_ROOT/docs/propuestas/unmapped.md"
  original="$(sha256sum "$CASE_ROOT/docs/propuestas/unmapped.md")"
  run env PRIORITY_REPO_ROOT="$CASE_ROOT" bash -c 'ulimit -f 1; exec python3 "$1" --dir "$2"' _ "$BACKFILL" "$CASE_ROOT/docs/propuestas"
  [ "$status" -ne 0 ]
  run bash -c 'test "$1" = "$(sha256sum "$2")"' _ "$original" "$CASE_ROOT/docs/propuestas/unmapped.md"
  [ "$status" -eq 0 ]
}
