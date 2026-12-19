#!/usr/bin/env bats
# Tests for script safety standards (Era 88)
# Ref: docs/rules/domain/security-check-patterns.md

setup() {
  cd "$BATS_TEST_DIRNAME/../.." || exit 1
  TMPDIR_SS=$(mktemp -d)
}

teardown() {
  rm -rf "$TMPDIR_SS"
}

@test "all hook scripts have set -uo pipefail" {
  missing=0
  for f in .opencode/hooks/*.sh; do
    [ -f "$f" ] || continue
    if [ "$(head -5 "$f" | grep -c 'set -uo pipefail')" -eq 0 ]; then
      echo "MISSING: $f" >&2
      missing=$((missing + 1))
    fi
  done
  [ "$missing" -eq 0 ]
}

@test "no eval usage in hook scripts" {
  found=0
  for f in .opencode/hooks/*.sh; do
    [ -f "$f" ] || continue
    if grep -n "eval " "$f" | grep -v "^[0-9]*:#" | grep -v "grep.*eval" | head -1 | grep -q .; then
      echo "EVAL FOUND: $f" >&2
      found=$((found + 1))
    fi
  done
  [ "$found" -eq 0 ]
}

@test "no unsafe eval usage in test scripts" {
  found=0
  for f in scripts/test-*.sh; do
    [ -f "$f" ] || continue
    # Allow eval inside check()/assert() function definitions (controlled test assertions)
    # Allow eval "$var" patterns used in assert/check test helpers (hardcoded assertions)
    if grep -n "eval " "$f" | grep -v "^[0-9]*:#" | grep -v "grep.*eval" | grep -v 'eval "\$' | head -1 | grep -q .; then
      echo "UNSAFE EVAL FOUND: $f" >&2
      found=$((found + 1))
    fi
  done
  [ "$found" -eq 0 ]
}

# Lista unica de usuarios genericos: la define confidentiality-scan.sh (HOME_GENERIC_USERS).
# Si SAVIA_HOME_USER es uno de ellos, se quita SOLO esa entrada exacta (el usuario real
# debe detectarse aunque coincida con un nombre generico).
generic_users() {
  local list
  list=$(grep -m1 '^HOME_GENERIC_USERS=' scripts/confidentiality-scan.sh | sed 's/^HOME_GENERIC_USERS="//; s/"$//')
  if [ -n "${SAVIA_HOME_USER:-}" ]; then
    printf '%s\n' "$list" | tr '|' '\n' | grep -Fvx -- "$SAVIA_HOME_USER" | paste -sd'|'
  else
    printf '%s\n' "$list"
  fi
}

@test "la lista de genericos sale del escaner y no esta vacia" {
  [ -n "$(SAVIA_HOME_USER= generic_users)" ]
}

@test "SAVIA_HOME_USER quita solo la entrada exacta, no subcadenas" {
  out=$(SAVIA_HOME_USER=u generic_users)
  echo "$out" | tr '|' '\n' | grep -qx "users"
  echo "$out" | tr '|' '\n' | grep -qx "user"
  echo "$out" | tr '|' '\n' | grep -qx "ubuntu"
  ! echo "$out" | tr '|' '\n' | grep -qx "u"
}

@test "no hardcoded /home/<usuario-real> paths in scripts" {
  # Runs everywhere (CI user is "runner"): flags any /home/<name> literal in non-comment
  # lines unless <name> is a generic placeholder. SAVIA_HOME_USER removes the local real
  # user from the generic list so that it is always flagged.
  generic=$(generic_users)
  [ -n "$generic" ]
  found=0
  for f in scripts/*.sh; do
    [ -f "$f" ] || continue
    basename "$f" | grep -q "vuln-scan" && continue
    if grep -v '^[[:space:]]*#' "$f" | grep -oE '/home/[A-Za-z0-9_.-]+' | sed 's|/home/||' | grep -Evx "$generic" | head -1 | grep -q .; then
      echo "HARDCODED: $f" >&2
      found=$((found + 1))
    fi
  done
  [ "$found" -eq 0 ]
}

@test "core scripts have set -uo pipefail" {
  core_scripts="security-scan.sh vuln-scan.sh coverage-report.sh audit-test-quality.sh generate-index.sh workspace-health.sh"
  missing=0
  for name in $core_scripts; do
    f="scripts/$name"
    [ -f "$f" ] || continue
    if [ "$(grep -c 'set -[a-z]*uo pipefail' "$f")" -eq 0 ]; then
      echo "MISSING: $f" >&2
      missing=$((missing + 1))
    fi
  done
  [ "$missing" -eq 0 ]
}

# ── Negative cases ──

@test "no executable sudo invocations in hook scripts (string refs ok)" {
  found=0
  for f in .opencode/hooks/*.sh; do
    [ -f "$f" ] || continue
    # Exclude comments, echo/print strings, grep patterns
    if grep -n "sudo " "$f" | grep -v "^[0-9]*:#" | grep -v "grep" | grep -v "echo" | grep -v "print" | grep -v "BLOQUEADO" | head -1 | grep -q .; then
      echo "SUDO FOUND: $f" >&2
      found=$((found + 1))
    fi
  done
  [ "$found" -eq 0 ]
}

@test "no unguarded rm -rf / in scripts (strings and config ok)" {
  found=0
  for f in scripts/*.sh; do
    [ -f "$f" ] || continue
    # Exclude: comments, variables, /tmp, strings (echo, quotes, JSON)
    if grep -n 'rm -rf /' "$f" | grep -v "^[0-9]*:#" | grep -v '\$' | grep -v 'rm -rf /tmp' | grep -v '"' | grep -v "'" | head -1 | grep -q .; then
      echo "DANGEROUS RM: $f" >&2
      found=$((found + 1))
    fi
  done
  [ "$found" -eq 0 ]
}

# ── Edge cases ──

@test "hook scripts are not empty" {
  for f in .opencode/hooks/*.sh; do
    [ -f "$f" ] || continue
    [ -s "$f" ] || { echo "EMPTY: $f" >&2; return 1; }
  done
}

@test "no .sh files with Windows line endings and core files not empty" {
  local found=0
  for f in .opencode/hooks/*.sh; do
    [ -f "$f" ] || continue
    file "$f" | grep -q "CRLF" && found=$((found + 1))
  done
  [ "$found" -eq 0 ]
  for f in scripts/validate-ci-local.sh scripts/memory-store.sh; do
    [ -f "$f" ] && [ -s "$f" ]
  done
}

@test "hook scripts use bash shebang" {
  for f in .opencode/hooks/*.sh; do
    [ -f "$f" ] || continue
    local first; first=$(head -1 "$f")
    [[ "$first" == *"bash"* ]] || [[ "$first" == *"sh"* ]]
  done
}

@test "hook count is not zero and matches the count declared in CLAUDE.md" {
  local count declared
  count=$(ls .opencode/hooks/*.sh 2>/dev/null | wc -l)
  [ "$count" -ge 5 ]
  # A fixed cap drifted as hooks were added; the declared count is the contract.
  # CLAUDE.md declares «hooks(127/135reg)»: the first number is the .sh files on disk.
  declared=$(grep -oE 'hooks\([0-9]+' CLAUDE.md | head -1 | grep -oE '[0-9]+')
  [ -n "$declared" ]
  [ "$count" -eq "$declared" ]
}

@test "scripts handle nonexistent hook dir gracefully" {
  run bash -c "ls /nonexistent-$$/.opencode/hooks/*.sh 2>/dev/null | wc -l"
  [ "$status" -eq 0 ]
  [ "$output" = "0" ]
}
