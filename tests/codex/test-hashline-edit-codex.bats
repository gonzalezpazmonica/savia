#!/usr/bin/env bats

setup() {
  TEST_TMP="$(mktemp -d "$BATS_TEST_TMPDIR/case.XXXXXX")"
  EDIT_SCRIPT="$BATS_TEST_DIRNAME/../../scripts/hashline-edit.sh"
  GUARD_SCRIPT="$BATS_TEST_DIRNAME/../../scripts/hashline-guard.sh"
  export HASHLINE_LOG="$TEST_TMP/hashline.log"
}

teardown() {
  rm -rf "$TEST_TMP"
}

@test "replacement payload stays literal, including shell and Python syntax" {
  file="$TEST_TMP/literal.txt"
  marker="$TEST_TMP/executed"
  printf 'before\nTARGET\nafter\n' > "$file"
  payload="'''__import__('os').system('touch $marker')''' \$(touch $marker) \`touch $marker\` \\\\"

  run bash "$EDIT_SCRIPT" "$file" TARGET "$payload"
  [ "$status" -eq 0 ]
  [ "$(cat "$file")" = "$(printf "before\n%s\nafter" "$payload")" ]
  [ ! -e "$marker" ]
}

@test "non UTF-8 replacement bytes are written literally" {
  file="$TEST_TMP/non-utf8.txt"
  printf 'before\nTARGET\nafter\n' > "$file"
  bad_byte=$'\377'
  run bash "$EDIT_SCRIPT" "$file" TARGET "$bad_byte"
  [ "$status" -eq 0 ]
  printf 'before\n\377\nafter\n' > "$TEST_TMP/expected"
  cmp -s "$TEST_TMP/expected" "$file"
}

@test "unexpected guard failure aborts before changing the file" {
  file="$TEST_TMP/guard-error.txt"
  hook="$TEST_TMP/BASH_ENV"
  printf 'before\nTARGET\nafter\n' > "$file"
  cat > "$hook" <<'HOOK'
case "$0" in
  */hashline-guard.sh) exit 7 ;;
esac
HOOK

  run env BASH_ENV="$hook" bash "$EDIT_SCRIPT" "$file" TARGET changed
  [ "$status" -eq 3 ]
  [ "$(cat "$file")" = "$(printf 'before\nTARGET\nafter')" ]
}

@test "expected anchor hash rejects a concurrent context change" {
  file="$TEST_TMP/stale.txt"
  printf 'before\nTARGET\nafter\n' > "$file"
  run bash "$GUARD_SCRIPT" anchor "$file" 2
  [ "$status" -eq 0 ]
  expected_hash="${lines[0]}"
  printf 'changed\nTARGET\nafter\n' > "$file"

  run bash "$EDIT_SCRIPT" "$file" TARGET changed "$expected_hash"
  [ "$status" -eq 1 ]
  [ "$(cat "$file")" = "$(printf 'changed\nTARGET\nafter')" ]
}

@test "simultaneous distinct edits preserve both replacements and file integrity" {
  file="$TEST_TMP/concurrent.txt"
  barrier="$TEST_TMP/barrier"
  mkdir -p "$barrier" "$TEST_TMP/bin"
  printf 'alpha\nbeta\nomega\n' > "$file"
  real_python3="$(command -v python3)"
  cat > "$TEST_TMP/bin/python3" <<'PYWRAPPER'
#!/usr/bin/env bash
marker="$BARRIER_DIR/$BASHPID"
: > "$marker"
while [[ $(find "$BARRIER_DIR" -maxdepth 1 -type f | wc -l) -lt 2 ]]; do :; done
exec "$REAL_PYTHON3" "$@"
PYWRAPPER
  chmod +x "$TEST_TMP/bin/python3"

  PATH="$TEST_TMP/bin:$PATH" BARRIER_DIR="$barrier" REAL_PYTHON3="$real_python3" \
    bash "$EDIT_SCRIPT" "$file" alpha ALPHA &
  first_pid=$!
  PATH="$TEST_TMP/bin:$PATH" BARRIER_DIR="$barrier" REAL_PYTHON3="$real_python3" \
    bash "$EDIT_SCRIPT" "$file" beta BETA &
  second_pid=$!
  wait "$first_pid"
  first_status=$?
  wait "$second_pid"
  second_status=$?

  [ "$first_status" -eq 0 ]
  [ "$second_status" -eq 0 ]
  [ "$(cat "$file")" = "$(printf 'ALPHA\nBETA\nomega')" ]
}

@test "guard check accepts unchanged anchors clipped at first and last lines" {
  file="$TEST_TMP/boundaries.txt"
  printf 'first\nmiddle\nlast\n' > "$file"

  run bash "$GUARD_SCRIPT" anchor "$file" 1
  [ "$status" -eq 0 ]
  first_hash="${lines[0]}"
  first_context="$(printf '%s\n' "${lines[@]:1}")"
  run bash "$GUARD_SCRIPT" check "$file" "$first_context" "$first_hash"
  [ "$status" -eq 0 ]

  run bash "$GUARD_SCRIPT" anchor "$file" 3
  [ "$status" -eq 0 ]
  last_hash="${lines[0]}"
  last_context="$(printf '%s\n' "${lines[@]:1}")"
  run bash "$GUARD_SCRIPT" check "$file" "$last_context" "$last_hash"
  [ "$status" -eq 0 ]
}
