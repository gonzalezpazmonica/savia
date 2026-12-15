#!/usr/bin/env bats

setup() {
  ROOT="$(git -C "$BATS_TEST_DIRNAME" rev-parse --show-toplevel)"
  FIXTURE="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$FIXTURE/scripts" "$FIXTURE/bin" "$FIXTURE/.claude/hooks/lib"
  cp "$ROOT/scripts/security-auto-remediation.sh" "$ROOT/scripts/security-remediation-generator.py" "$ROOT/scripts/security-audit-all.sh" "$FIXTURE/scripts/"
  cp "$ROOT/.claude/hooks/lib/gate-result.sh" "$FIXTURE/.claude/hooks/lib/"
  printf '#!/bin/sh\nprintf "%%s\\n" "$TEST_REPO"\n' > "$FIXTURE/bin/git"
  chmod +x "$FIXTURE/bin/git"
  export TEST_REPO="$FIXTURE" PATH="$FIXTURE/bin:$PATH"
}

@test "finding and metadata are data and survive JSON encoding" {
  local finding=$'triple quotes """ and newline\nbackslash \\'
  run env SAVIA_AUTO_REMEDIATION=on bash "$FIXTURE/scripts/security-auto-remediation.sh" --finding "$finding" --file $'x"\n.py' --severity medium
  [ "$status" -eq 0 ]
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["finding"] == sys.argv[1] and d["fix_file"].endswith(".md") and d["severity"] == "medium"' "$finding"
}

@test "output symlink is rejected without writing outside repository" {
  mkdir -p "$FIXTURE/output" "$BATS_TEST_TMPDIR/outside"
  ln -s "$BATS_TEST_TMPDIR/outside" "$FIXTURE/output/security-fixes"
  run env SAVIA_AUTO_REMEDIATION=on bash "$FIXTURE/scripts/security-auto-remediation.sh" --finding test --severity medium
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/outside")" ]
}

@test "missing scanners produce UNKNOWN instead of PASS" {
  run bash "$FIXTURE/scripts/security-audit-all.sh" --json
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["verdict"]=="UNKNOWN" and d["result"]=="unknown" and len(d["gaps"])==4, d'
}

@test "not_actionable requires a location and explanation rather than arbitrary acceptance" {
  printf '%s\n' '{"findings":[{"id":"S1","severity":"critical","disposition":"not_actionable","counter_evidence":"accepted by operator"}]}' > "$BATS_TEST_TMPDIR/report.json"
  run python3 "$ROOT/scripts/security-disposition-validate.py" "$BATS_TEST_TMPDIR/report.json"
  [ "$status" -eq 1 ]
  printf '%s\n' '{"findings":[{"id":"S1","disposition":"not_actionable","counter_evidence":"src/control.py:12"}]}' > "$BATS_TEST_TMPDIR/report.json"
  run python3 "$ROOT/scripts/security-disposition-validate.py" "$BATS_TEST_TMPDIR/report.json"
  [ "$status" -eq 1 ]
  printf '%s\n' '{"findings":[{"id":"S1","disposition":"not_actionable","counter_evidence":"src/control.py:12 valida con allowlist"}]}' > "$BATS_TEST_TMPDIR/report.json"
  run python3 "$ROOT/scripts/security-disposition-validate.py" "$BATS_TEST_TMPDIR/report.json"
  [ "$status" -eq 0 ]
}
