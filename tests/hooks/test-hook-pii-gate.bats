#!/usr/bin/env bats
# Tests for hook-pii-gate.sh — PII detection pre-commit hook
# Ref: pii-sanitization.md, security-check-patterns.md

SCRIPT="$BATS_TEST_DIRNAME/../../scripts/hook-pii-gate.sh"

setup() {
  export TMPDIR_TEST=$(mktemp -d)
  GIT_REPO="$TMPDIR_TEST/repo"
  mkdir -p "$GIT_REPO"
  git -C "$GIT_REPO" init --quiet
  git -C "$GIT_REPO" config user.email "test@test.com"
  git -C "$GIT_REPO" config user.name "Test"
  cd "$GIT_REPO"
}

teardown() {
  cd /
  rm -rf "$TMPDIR_TEST"
}

# ── Structure ──

@test "pii-gate: script is valid bash" {
  bash -n "$SCRIPT"
}

@test "pii-gate: has set safety and error handling" {
  grep -q 'set -uo pipefail\|trap' "$SCRIPT"
}

@test "pii-gate: log_finding function exists" {
  grep -q 'log_finding' "$SCRIPT"
}

@test "pii-gate: should_skip_file function exists" {
  grep -q 'should_skip_file' "$SCRIPT"
}

@test "pii-gate: check_pii function exists" {
  grep -q 'check_pii' "$SCRIPT"
}

# ── Positive cases ──

@test "pii-gate: disabled by default (no PII_CHECK_ENABLED)" {
  unset PII_CHECK_ENABLED
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "pii-gate: clean file passes" {
  export PII_CHECK_ENABLED=true
  echo "This is clean code without any PII" > clean.txt
  git add clean.txt
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No PII"* ]]
}

@test "pii-gate: no staged files exits clean" {
  export PII_CHECK_ENABLED=true
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "pii-gate: ignores test/example emails" {
  export PII_CHECK_ENABLED=true
  echo "contact: user@example.com" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
}

# ── Negative cases (detections) ──

@test "pii-gate: detects real email addresses" {
  export PII_CHECK_ENABLED=true
  echo "contact: john.doe@realcompany.com" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
}

@test "pii-gate: detects DNI pattern" {
  export PII_CHECK_ENABLED=true
  echo "DNI: 12345678A" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"DNI"* ]]
}

@test "pii-gate: detects private IP" {
  export PII_CHECK_ENABLED=true
  echo "server: 192.168.1.100" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Private-IP"* ]]
}

@test "pii-gate: detects GitHub token pattern" {
  export PII_CHECK_ENABLED=true
  echo "key: ghp_1234567890abcdef1234567890abcdef1234" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"API-Key"* ]]
}

# ── Edge cases ──

@test "pii-gate: skips binary files" {
  export PII_CHECK_ENABLED=true
  echo "john@realcorp.com" > test.png
  git add test.png
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "pii-gate: skips gitignored files" {
  export PII_CHECK_ENABLED=true
  echo "*.secret" > .gitignore
  echo "john@realcorp.com" > leak.secret
  git add .gitignore
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "pii-gate: multiple findings in same file" {
  export PII_CHECK_ENABLED=true
  printf "email: john@corp.com\nip: 10.0.0.1\n" > multi.txt
  git add multi.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
  [[ "$output" == *"Private-IP"* ]]
}

@test "pii-gate: empty staged file passes" {
  export PII_CHECK_ENABLED=true
  touch empty.txt
  git add empty.txt
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
}

# ── Coverage breadth ──

@test "pii-gate: API key patterns are defined in script" {
  grep -q 'AKIA' "$SCRIPT"
  grep -q 'AIza' "$SCRIPT"
  grep -q 'ghp_' "$SCRIPT"
}

@test "pii-gate: IBAN detection pattern exists" {
  grep -q 'IBAN\|iban' "$SCRIPT"
}

@test "pii-gate: company form detection exists" {
  grep -q 'S\.L\.\|S\.A\.\|Ltd\|GmbH' "$SCRIPT"
}

@test "pii-gate: findings counter uses file (not subshell var)" {
  # Regression: old version used pipe subshell that never propagated FINDINGS
  grep -q 'FINDINGS_FILE\|mktemp' "$SCRIPT"
}

# ── Auditoría externa 2026-12-11 (context-sanitize r2) ──

@test "pii-gate: detects email at common provider (gmail)" {
  export PII_CHECK_ENABLED=true
  echo "contact: alice@gmail.com" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
}

@test "pii-gate: detects email at outlook and github domains" {
  export PII_CHECK_ENABLED=true
  printf "a: bob@outlook.com\nb: carol@github.com\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"2 finding"* ]]
}

@test "pii-gate: real email next to an example email on the same line is still detected" {
  export PII_CHECK_ENABLED=true
  echo "a: user@example.com b: alice@realcompany.org" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
}

@test "pii-gate: detects international phone number" {
  export PII_CHECK_ENABLED=true
  echo "tel: +34 612 345 678" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Phone"* ]]
}

@test "pii-gate: detects national 9-digit mobile number" {
  export PII_CHECK_ENABLED=true
  echo "tel: 612345678" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Phone"* ]]
}

@test "pii-gate: dates, versions and short numbers are not phones" {
  export PII_CHECK_ENABLED=true
  printf "date: 2026-12-11\nversion: 1.2.3\nbuild 612345\nport 8080\nsize 1234567\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Phone"* ]]
}

@test "pii-gate: email hidden with zero-width space is detected" {
  export PII_CHECK_ENABLED=true
  printf 'contact: alice@real\xe2\x80\x8bcompany.org\n' > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
}

@test "pii-gate: fails closed when git cannot list staged files" {
  export PII_CHECK_ENABLED=true
  mkdir "$TMPDIR_TEST/norepo"
  cd "$TMPDIR_TEST/norepo"
  export GIT_CEILING_DIRECTORIES="$TMPDIR_TEST"
  run bash "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ "$output" != *"No staged files"* ]]
}

@test "pii-gate: file name with newline does not bypass the scan" {
  export PII_CHECK_ENABLED=true
  name=$(printf 'private\nname.txt')
  echo "contact: alice@realcompany.org" > "$name"
  git add -- "$name"
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
}

@test "pii-gate: fails closed when a staged blob cannot be read" {
  export PII_CHECK_ENABLED=true
  echo "clean" > test.txt
  git add test.txt
  # corrupt the blob: git show on it now fails
  blob=$(git rev-parse :test.txt)
  chmod u+w ".git/objects/${blob:0:2}/${blob:2}"
  echo garbage > ".git/objects/${blob:0:2}/${blob:2}"
  run bash "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ "$output" != *"No PII patterns detected"* ]]
}

@test "pii-gate: fails closed when the normalizer is unavailable" {
  export PII_CHECK_ENABLED=true
  echo "clean text" > test.txt
  git add test.txt
  export PII_NORMALIZE_SCRIPT="$TMPDIR_TEST/does-not-exist.py"
  run bash "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ "$output" != *"No PII patterns detected"* ]]
}

# ── Revisión independiente r1 (2026-12-11) ──

@test "pii-gate: type change (symlink to regular file) is still scanned" {
  export PII_CHECK_ENABLED=true
  ln -s target.txt link.txt
  git add link.txt
  git commit --quiet -m "add symlink"
  unlink link.txt
  echo "contact: alice@realcompany.org" > link.txt
  git add link.txt
  [[ "$(git diff --cached --name-status)" == T* ]]
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
}

@test "pii-gate: international-only phone formats are detected" {
  export PII_CHECK_ENABLED=true
  printf "a: +44 20 7946 0958\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Phone"* ]]
}

@test "pii-gate: 00-prefixed international phone is detected" {
  export PII_CHECK_ENABLED=true
  printf "a: 0049 30 1234567\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Phone"* ]]
}

@test "pii-gate: spanish 3-2-2-2 mobile format is detected" {
  export PII_CHECK_ENABLED=true
  echo "tel: 612 34 56 78" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Phone"* ]]
}

@test "pii-gate: spanish 2-3-2-2 landline format is detected" {
  export PII_CHECK_ENABLED=true
  echo "tel: 91 123 45 67" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Phone"* ]]
}

@test "pii-gate: bare 9-digit integers (sizes, ids) are not phones" {
  export PII_CHECK_ENABLED=true
  printf "size 734003200 bytes\nid=912345678\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Phone"* ]]
}

@test "pii-gate: 9-digit number with phone context is detected" {
  export PII_CHECK_ENABLED=true
  echo "Móvil: 612345678" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Phone"* ]]
}

@test "pii-gate: git ssh remote URL is not an email" {
  export PII_CHECK_ENABLED=true
  printf "remote: git@github.com:org/repo.git\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Email"* ]]
}

@test "pii-gate: personal github noreply address is still an email" {
  export PII_CHECK_ENABLED=true
  printf "a: 123+someone@users.noreply.github.com\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
}

@test "pii-gate: a personal address at github.com is still an email" {
  export PII_CHECK_ENABLED=true
  printf "a: carol@github.com\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
}

# ── Rediseño r3 (2026-12-12): enumeración de tipos de entrada staged ──
# Entradas posibles en el índice: 100644/100755 (blob), 120000 (symlink, su
# blob es el destino) y 160000 (gitlink: un commit de otro repo, sin blob).

@test "pii-gate: staged submodule pointer (gitlink 160000) does not block" {
  export PII_CHECK_ENABLED=true
  git update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
  [[ "$(git ls-files -s -- sub)" == 160000* ]]
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"fail-closed"* ]]
}

@test "pii-gate: gitlink next to a file with PII still detects the PII" {
  export PII_CHECK_ENABLED=true
  git update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
  printf "a: alice@realcompany.org\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
}

@test "pii-gate: gitlink next to an unreadable regular blob still fails closed" {
  export PII_CHECK_ENABLED=true
  git update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
  echo "clean" > test.txt
  git add test.txt
  blob=$(git rev-parse :test.txt)
  chmod u+w ".git/objects/${blob:0:2}/${blob:2}"
  echo garbage > ".git/objects/${blob:0:2}/${blob:2}"
  run bash "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"fail-closed"* ]]
}

@test "pii-gate: git@ at a non-forge host is still an email" {
  export PII_CHECK_ENABLED=true
  printf "remote: git@myhost.com\n" > test.txt
  git add test.txt
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Email"* ]]
}
