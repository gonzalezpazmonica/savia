#!/bin/bash
# test-update-system.sh — Tests del sistema de actualización de pm-workspace
set -euo pipefail

PASS=0
FAIL=0
WORKSPACE_DIR="${PM_WORKSPACE_ROOT:-$HOME/claude}"

pass() { PASS=$((PASS+1)); echo "  ✅ $1"; }
fail() { FAIL=$((FAIL+1)); echo "  ❌ $1"; }

check_file() {
  local file="$WORKSPACE_DIR/$1"
  local label="$2"
  [ -f "$file" ] && pass "Existe: $label" || fail "No existe: $label"
}

check_contains() {
  local file="$WORKSPACE_DIR/$1"
  local pattern="$2"
  local label="$3"
  if grep -q "$pattern" "$file" 2>/dev/null; then
    pass "Contiene '$pattern' en $label"
  else
    fail "No contiene '$pattern' en $label"
  fi
}

check_executable() {
  local file="$WORKSPACE_DIR/$1"
  local label="$2"
  [ -x "$file" ] && pass "Ejecutable: $label" || fail "No ejecutable: $label"
}

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🧪 Test Suite: Update System"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

echo ""
echo "📄 Ficheros del sistema de actualización"
check_file "scripts/update.sh" "scripts/update.sh"
check_executable "scripts/update.sh" "scripts/update.sh"
check_file ".opencode/commands/update.md" ".opencode/commands/update.md"

echo ""
echo "🔧 Contenido de scripts/update.sh"
check_contains "scripts/update.sh" "do_check" "update.sh"
check_contains "scripts/update.sh" "do_install" "update.sh"
check_contains "scripts/update.sh" "do_status" "update.sh"
check_contains "scripts/update.sh" "do_config" "update.sh"
check_contains "scripts/update.sh" "get_local_version" "update.sh"
check_contains "scripts/update.sh" "get_remote_version" "update.sh"
check_contains "scripts/update.sh" "verify_protected_data" "update.sh"
check_contains "scripts/update.sh" "PROTECTED_PATHS" "update.sh"
check_contains "scripts/update.sh" "git stash" "update.sh"
check_contains "scripts/update.sh" "fetch --tags" "update.sh"
check_contains "scripts/update.sh" "merge --abort" "update.sh"
check_contains "scripts/update.sh" "pm-workspace" "update.sh"

echo ""
echo "📋 Contenido de update.md (comando)"
check_contains ".opencode/commands/update.md" "name: update" "update.md"
check_contains ".opencode/commands/update.md" "check" "update.md"
check_contains ".opencode/commands/update.md" "install" "update.md"
check_contains ".opencode/commands/update.md" "auto-on" "update.md"
check_contains ".opencode/commands/update.md" "auto-off" "update.md"
check_contains ".opencode/commands/update.md" "status" "update.md"
check_contains ".opencode/commands/update.md" "Savia" "update.md"
check_contains ".opencode/commands/update.md" "context-map.md" "update.md"
check_contains ".opencode/commands/update.md" "NUNCA" "update.md"
check_contains ".opencode/commands/update.md" "Datos protegidos" "update.md"
check_contains ".opencode/commands/update.md" "profiles/users" "update.md"
check_contains ".opencode/commands/update.md" "YAML" "update.md"

echo ""
echo "🪝 Integración con session-init.sh"
check_contains ".opencode/hooks/session-init.sh" "Update:" "session-init.sh"
check_contains ".opencode/hooks/session-init.sh" "update-config" "session-init.sh"
check_contains ".opencode/hooks/session-init.sh" "auto_check" "session-init.sh"
check_contains ".opencode/hooks/session-init.sh" "last_check" "session-init.sh"
check_contains ".opencode/hooks/session-init.sh" "604800" "session-init.sh"
check_contains ".opencode/hooks/session-init.sh" "releases/latest" "session-init.sh"
check_contains ".opencode/hooks/session-init.sh" "/update" "session-init.sh"

echo ""
echo "📖 Integración con CLAUDE.md"
check_contains "CLAUDE.md" "/update" "CLAUDE.md"
# Dynamically check command count
EXPECTED_COUNT=$(ls -1 ".claude/commands"/*.md 2>/dev/null | wc -l)
if grep -q "commands/ ($EXPECTED_COUNT)" "CLAUDE.md" 2>/dev/null; then
  pass "CLAUDE.md has correct dynamic command count"
else
  fail "CLAUDE.md command count mismatch (expected: $EXPECTED_COUNT)"
fi

echo ""
echo "📖 Integración con README.md"
check_contains "README.md" "/update" "README.md"
check_contains "README.md" "comando "README.md"

echo ""
echo "📖 Integración con README.en.md"
check_contains "README.en.md" "/update" "README.en.md"
check_contains "README.en.md" "command "README.en.md"

echo ""
echo "⚙️  Hook produce JSON válido (con update check)"
HOOK_OUTPUT=$(cd "$WORKSPACE_DIR" && bash .opencode/hooks/session-init.sh 2>/dev/null)
if echo "$HOOK_OUTPUT" | jq . >/dev/null 2>&1; then
  pass "session-init.sh produce JSON válido"
else
  fail "session-init.sh NO produce JSON válido"
fi
if echo "$HOOK_OUTPUT" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null | grep -q "PM-Workspace"; then
  pass "Hook incluye contexto PM-Workspace"
else
  fail "Hook NO incluye contexto PM-Workspace"
fi

echo ""
echo "🔒 Datos protegidos documentados"
for path in "profiles/users" "projects" "output" "CLAUDE.local.md" "decision-log.md" "pm-config.local.md"; do
  check_contains ".opencode/commands/update.md" "$path" "update.md protección de $path"
  check_contains "scripts/update.sh" "$path" "update.sh protección de $path"
done

echo ""
echo "🧪 update.sh status funciona"
STATUS_OUTPUT=$(cd "$WORKSPACE_DIR" && bash scripts/update.sh status 2>&1)
if echo "$STATUS_OUTPUT" | grep -q "Versión actual"; then
  pass "update.sh status muestra versión"
else
  fail "update.sh status NO muestra versión"
fi
if echo "$STATUS_OUTPUT" | grep -q "Auto-check"; then
  pass "update.sh status muestra auto-check"
else
  fail "update.sh status NO muestra auto-check"
fi

echo ""
echo "🧬 install contra remoto git sintético (código de salida y efectos)"
SCRIPT_UNDER_TEST="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/update.sh"
source "$(dirname "$SCRIPT_UNDER_TEST")/lib/path-contain.sh"
SYN_BASE="$(mktemp -d "${TMPDIR:-/tmp}/update-syn.XXXXXX")"
SYN_ROOT="$SYN_BASE/root"
mkdir -p "$SYN_ROOT"
trap 'safe_rm_rf "$SYN_BASE" "$SYN_ROOT"; rmdir "$SYN_BASE" 2>/dev/null || true' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

# syn_make <name> : crea origin.git + ws (clon) con un commit base en main.
syn_make() {
  local d="$SYN_ROOT/$1"
  mkdir -p "$d/home"
  git init -q --bare -b main "$d/origin.git"
  git clone -q "$d/origin.git" "$d/ws" 2>/dev/null
  git -C "$d/ws" checkout -q -b main 2>/dev/null || true
  printf 'base\n' > "$d/ws/f.txt"
  printf '## [1.0.0] - base\n' > "$d/ws/CHANGELOG.md"
  git -C "$d/ws" add f.txt CHANGELOG.md
  git -C "$d/ws" commit -q -m base
  git -C "$d/ws" push -q origin main
}
# syn_remote_commit <name> <contenido> : añade un commit nuevo a origin/main.
syn_remote_commit() {
  local d="$SYN_ROOT/$1"
  git clone -q "$d/origin.git" "$d/other" 2>/dev/null
  printf '%s\n' "$2" > "$d/other/f.txt"
  git -C "$d/other" commit -q -am remoto
  git -C "$d/other" push -q origin main
}
# syn_install <name> : ejecuta install; deja el rc en SYN_RC y la salida en SYN_OUT.
syn_install() {
  local d="$SYN_ROOT/$1"
  SYN_RC=0
  SYN_OUT=$(env HOME="$d/home" PM_WORKSPACE_ROOT="$d/ws" ${SYN_LC:+LC_ALL=$SYN_LC} bash "$SCRIPT_UNDER_TEST" install 2>&1) || SYN_RC=$?
}

# Caso 1: directorio protegido con datos locales sin ignorar -> falla cerrado.
syn_make dir
mkdir -p "$SYN_ROOT/dir/ws/projects/cliente"
printf 'datos\n' > "$SYN_ROOT/dir/ws/projects/cliente/datos.md"
syn_remote_commit dir remoto1
HEAD_BEFORE=$(git -C "$SYN_ROOT/dir/ws" rev-parse HEAD)
syn_install dir
[ "$SYN_RC" -ne 0 ] && pass "dir protegido sin ignorar: install sale con rc!=0 (rc=$SYN_RC)" \
  || fail "dir protegido sin ignorar: install sale con rc=0"
[ "$(git -C "$SYN_ROOT/dir/ws" rev-parse HEAD)" = "$HEAD_BEFORE" ] \
  && pass "dir protegido sin ignorar: HEAD no avanza" \
  || fail "dir protegido sin ignorar: HEAD avanzó"
[ -f "$SYN_ROOT/dir/ws/projects/cliente/datos.md" ] \
  && pass "dir protegido sin ignorar: datos locales intactos" \
  || fail "dir protegido sin ignorar: datos locales perdidos"

# Caso 2 (control): el mismo directorio ignorado -> install aplica la actualización.
syn_make dirok
mkdir -p "$SYN_ROOT/dirok/ws/projects/cliente"
printf 'datos\n' > "$SYN_ROOT/dirok/ws/projects/cliente/datos.md"
printf 'projects/*\n' > "$SYN_ROOT/dirok/ws/.git/info/exclude"
syn_remote_commit dirok remoto1
syn_install dirok
[ "$SYN_RC" -eq 0 ] && pass "dir protegido ignorado: install rc=0" \
  || fail "dir protegido ignorado: install rc=$SYN_RC"
[ "$(git -C "$SYN_ROOT/dirok/ws" rev-parse HEAD)" = "$(git -C "$SYN_ROOT/dirok/origin.git" rev-parse main)" ] \
  && pass "dir protegido ignorado: HEAD = origin/main" \
  || fail "dir protegido ignorado: HEAD no avanzó"

# Casos 3 y 4 con git en el idioma ambiente y en LC_ALL=C: la detección del
# stash no debe depender del idioma de git.
for LCV in ambiente C; do
  if [ "$LCV" = "C" ]; then export SYN_LC=C; else unset SYN_LC; fi

  # Caso 3: stash pop con conflicto -> rc!=0, stash conservado, HEAD actualizado.
  syn_make "pop-$LCV"
  printf 'local\n' > "$SYN_ROOT/pop-$LCV/ws/f.txt"
  syn_remote_commit "pop-$LCV" remoto-distinto
  syn_install "pop-$LCV"
  [ "$SYN_RC" -ne 0 ] && pass "[$LCV] stash pop fallido: install sale con rc!=0 (rc=$SYN_RC)" \
    || fail "[$LCV] stash pop fallido: install sale con rc=0"
  [ -n "$(git -C "$SYN_ROOT/pop-$LCV/ws" stash list)" ] \
    && pass "[$LCV] stash pop fallido: el stash se conserva" \
    || fail "[$LCV] stash pop fallido: el stash se perdió"
  [ "$(git -C "$SYN_ROOT/pop-$LCV/ws" rev-parse HEAD)" = "$(git -C "$SYN_ROOT/pop-$LCV/origin.git" rev-parse main)" ] \
    && pass "[$LCV] stash pop fallido: HEAD = origin/main" \
    || fail "[$LCV] stash pop fallido: HEAD no avanzó"

  # Caso 4 (control): stash restaurable -> rc=0 y cambio local presente.
  syn_make "popok-$LCV"
  printf 'base\nlocal\n' > "$SYN_ROOT/popok-$LCV/ws/f.txt"
  git clone -q "$SYN_ROOT/popok-$LCV/origin.git" "$SYN_ROOT/popok-$LCV/other" 2>/dev/null
  printf 'nuevo\n' > "$SYN_ROOT/popok-$LCV/other/g.txt"
  git -C "$SYN_ROOT/popok-$LCV/other" add g.txt
  git -C "$SYN_ROOT/popok-$LCV/other" commit -q -m remoto-g
  git -C "$SYN_ROOT/popok-$LCV/other" push -q origin main
  syn_install "popok-$LCV"
  [ "$SYN_RC" -eq 0 ] && pass "[$LCV] stash restaurable: install rc=0" \
    || fail "[$LCV] stash restaurable: install rc=$SYN_RC"
  grep -q '^local$' "$SYN_ROOT/popok-$LCV/ws/f.txt" \
    && pass "[$LCV] stash restaurable: cambio local restaurado" \
    || fail "[$LCV] stash restaurable: cambio local perdido"
done
unset SYN_LC

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
TOTAL=$((PASS + FAIL))
echo "📊 Resultado: $PASS/$TOTAL tests passed ($FAIL failed)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
if [ "$FAIL" -eq 0 ]; then
  echo "✅ Todos los tests pasaron"
else
  echo "❌ Hay tests fallidos"
  exit 1
fi
