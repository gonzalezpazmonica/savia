#!/bin/bash
# test-company-repo.sh — Tests for Company Savia branch-based architecture
# Uso: bash scripts/test-company-repo.sh
# Tests: bare repo + main + exchange + user/{handle} orphan branches

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; NC='\033[0m'
PASS=0; FAIL=0; TOTAL=0
SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"

# check "desc" cmd args...: ejecuta el comando y marca el resultado real.
# Un fallo muestra su stderr (antes se ocultaba) y NO aborta el test por set -e.
check() {
  local desc="$1" err rc=0; shift
  TOTAL=$((TOTAL + 1))
  err=$("$@" 2>&1 >/dev/null) || rc=$?
  if [ "$rc" -eq 0 ]; then PASS=$((PASS + 1)); echo -e "${GREEN}✅ $desc${NC}"
  else FAIL=$((FAIL + 1)); echo -e "${RED}❌ $desc (rc=$rc)${NC}"; [ -n "$err" ] && echo "   $err" | head -5; fi
}

# check_fails "desc" cmd...: el comando DEBE fallar (caso negativo)
check_fails() {
  local desc="$1" rc=0; shift
  TOTAL=$((TOTAL + 1))
  "$@" >/dev/null 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then PASS=$((PASS + 1)); echo -e "${GREEN}✅ $desc${NC}"
  else FAIL=$((FAIL + 1)); echo -e "${RED}❌ $desc (debía fallar)${NC}"; fi
}

assert_file() {
  TOTAL=$((TOTAL + 1))
  [ -f "$2" ] && { PASS=$((PASS + 1)); echo -e "${GREEN}✅ $1${NC}"; } || { FAIL=$((FAIL + 1)); echo -e "${RED}❌ $1${NC}"; }
}

assert_contains() {
  TOTAL=$((TOTAL + 1))
  grep -q "$3" "$2" 2>/dev/null && { PASS=$((PASS + 1)); echo -e "${GREEN}✅ $1${NC}"; } || { FAIL=$((FAIL + 1)); echo -e "${RED}❌ $1${NC}"; }
}

assert_branch_file() {
  TOTAL=$((TOTAL + 1))
  git -C "$3" show "origin/$1:$2" >/dev/null 2>&1 && { PASS=$((PASS + 1)); echo -e "${GREEN}✅ $4${NC}"; } || { FAIL=$((FAIL + 1)); echo -e "${RED}❌ $4${NC}"; }
}

# Identidad git propia del test: no depende de la configuración del equipo
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

TMPDIR=$(mktemp -d)
BARE_REPO="$TMPDIR/bare.git"
CLONE="$TMPDIR/clone"
trap 'rm -rf "$TMPDIR"' EXIT

echo "━━━ Company Savia — Branch-Based Architecture ━━━"
check "1. Bare repo created" git init -q --bare "$BARE_REPO"

check "2. Init executed" bash "$SCRIPTS_DIR/company-repo-templates.sh" init "$CLONE" "test-org" "admin"

assert_file "3. README.md on main" "$CLONE/README.md"
assert_file "4. CODEOWNERS on main" "$CLONE/CODEOWNERS"
assert_file "5. directory.md on main" "$CLONE/directory.md"
assert_file "6. company/identity.md" "$CLONE/company/identity.md"
assert_file "7. company/org-chart.md" "$CLONE/company/org-chart.md"
assert_file "8. company/holidays.md" "$CLONE/company/holidays.md"
assert_file "9. company/conventions.md" "$CLONE/company/conventions.md"

cd "$CLONE"
git checkout -q -B main
check "10a. Remote added" git remote add origin "$BARE_REPO"
git add -A
check "10b. Main committed" git commit -q -m "init main"
check "10. Main branch pushed" git push -q -u origin main

check "11. Admin user branch created" bash "$SCRIPTS_DIR/company-repo-templates.sh" user-folders "$CLONE" "admin" "Admin" "admin"

assert_branch_file "user/admin" "profile.md" "$CLONE" "12. Admin profile.md"
assert_branch_file "user/admin" "inbox/unread/.gitkeep" "$CLONE" "13. Admin inbox/unread"
assert_contains "14. Directory has @admin" "$CLONE/directory.md" "@admin"

check "15. Branches pushed" git push -q --all

check "16. Alice user branch created" bash "$SCRIPTS_DIR/company-repo-templates.sh" user-folders "$CLONE" "alice" "Alice" "member"

assert_branch_file "user/alice" "profile.md" "$CLONE" "17. Alice profile.md"
assert_contains "18. Directory has @alice" "$CLONE/directory.md" "@alice"

check "19a. Alice branches pushed" git push -q --all
check "19. Exchange branch exists on origin" git rev-parse -q --verify refs/remotes/origin/exchange

# Casos negativos
check_fails "20. handle con path traversal rechazado" bash "$SCRIPTS_DIR/company-repo-templates.sh" user-folders "$CLONE" "../evil" "Evil" "member"
check_fails "21. init rechaza README.md symlink" bash -c 'mkdir -p "$1/c2"; ln -s "$1/x" "$1/c2/README.md"; bash "$2/company-repo-templates.sh" init "$1/c2" o admin' _ "$TMPDIR" "$SCRIPTS_DIR"
check_fails "22. privacy bloquea ref inexistente (fail-closed)" bash "$SCRIPTS_DIR/privacy-check-company.sh" "$CLONE" "nadie"

echo ""
echo "━━━ Results: $PASS/$TOTAL passed, $FAIL failed ━━━"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
