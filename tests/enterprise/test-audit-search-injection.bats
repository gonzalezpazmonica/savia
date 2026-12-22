#!/usr/bin/env bats
# Ref: SPEC-SE-037 — audit-search.sh: --since/--limit validated, values passed to psql as -v variables.
# psql is replaced by a double in PATH that dumps argv and stdin.

setup() {
  ROOT_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  SEARCH="$ROOT_DIR/scripts/enterprise/audit-search.sh"
  TMPD="$(mktemp -d)"
  mkdir -p "$TMPD/bin"
  cat > "$TMPD/bin/psql" <<STUB
#!/usr/bin/env bash
{ printf 'ARGV:'; printf ' [%s]' "\$@"; printf '\n'; echo 'STDIN:'; cat; } > "$TMPD/psql.dump" 2>/dev/null
touch "$TMPD/psql.called"
exit 0
STUB
  chmod +x "$TMPD/bin/psql"
  export PATH="$TMPD/bin:$PATH"
  export SAVIA_ENTERPRISE_DSN="postgres://stub/none"
  TENANT=123e4567-e89b-12d3-a456-426614174000
}

teardown() { rm -r -f "$TMPD"; }

@test "limit with second statement is rejected and psql is never called" {
  run bash "$SEARCH" --tenant "$TENANT" --since 2000-01-01 --limit '1; DELETE FROM audit_log; --'
  [ "$status" -ne 0 ]
  [ ! -e "$TMPD/psql.called" ]
}

@test "since with SQL payload is rejected and psql is never called" {
  run bash "$SEARCH" --tenant "$TENANT" --since "2000-01-01'::timestamptz; DELETE FROM audit_log; --" --limit 5
  [ "$status" -ne 0 ]
  [ ! -e "$TMPD/psql.called" ]
}

@test "non-numeric, zero, negative and over-max limits are rejected" {
  for v in abc 0 -1 10001 05 1.5 ""; do
    run bash "$SEARCH" --tenant "$TENANT" --limit "$v"
    [ "$status" -ne 0 ]
  done
  [ ! -e "$TMPD/psql.called" ]
}

@test "malformed since values are rejected" {
  for v in "2026-13" "20260101" "2026-01-01T10:00" "yesterday" "2026-01-01; select 1" ""; do
    run bash "$SEARCH" --tenant "$TENANT" --since "$v"
    [ "$status" -ne 0 ]
  done
  [ ! -e "$TMPD/psql.called" ]
}

@test "valid ISO datetime with zone and max limit reach psql as -v variables, not in SQL text" {
  run bash "$SEARCH" --tenant "$TENANT" --since 2026-01-02T03:04:05+01:00 --limit 10000
  [ "$status" -eq 0 ]
  [ -e "$TMPD/psql.called" ]
  grep -qF "since_arg=2026-01-02T03:04:05+01:00" "$TMPD/psql.dump"
  grep -qF "limit_n=10000" "$TMPD/psql.dump"
  sed -n '/^STDIN:/,$p' "$TMPD/psql.dump" > "$TMPD/stdin.txt"
  grep -qF ":'since_arg'" "$TMPD/stdin.txt"
  grep -qF ":'limit_n'" "$TMPD/stdin.txt"
  run grep -E "2026-01-02|10000" "$TMPD/stdin.txt"
  [ "$status" -ne 0 ]
}

@test "date-only since and duration since are accepted" {
  run bash "$SEARCH" --tenant "$TENANT" --since 2026-01-02 --limit 1
  [ "$status" -eq 0 ]
  rm -f "$TMPD/psql.called"
  run bash "$SEARCH" --tenant "$TENANT" --since 30d
  [ "$status" -eq 0 ]
  [ -e "$TMPD/psql.called" ]
}

@test "default invocation (7d, 50) still works and limit is a variable" {
  run bash "$SEARCH" --tenant "$TENANT" --table tenants
  [ "$status" -eq 0 ]
  grep -qF "limit_n=50" "$TMPD/psql.dump"
}
