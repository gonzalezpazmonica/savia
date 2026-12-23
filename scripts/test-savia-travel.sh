#!/bin/bash
# test-savia-travel.sh — Tests for Travel Mode (pack/verify/unpack)
# Uso: bash scripts/test-savia-travel.sh
# Llama a savia-travel.sh real sobre un workspace y un HOME temporales.

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; BLUE='\033[0;34m'; NC='\033[0m'
PASS=0; FAIL=0; TOTAL=0
SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"

assert() {  # assert <nombre> <comando...>
  local name="$1"; shift
  TOTAL=$((TOTAL + 1))
  if "$@" >/dev/null 2>&1; then PASS=$((PASS + 1)); echo -e "${GREEN}✅ $name${NC}"
  else FAIL=$((FAIL + 1)); echo -e "${RED}❌ $name${NC}"; fi
}
rejects() { ! "$@"; }

# ── Setup ────────────────────────────────────────────────────────────
TMPDIR_BASE=$(mktemp -d)
WS="$TMPDIR_BASE/workspace"
USB_DIR="$TMPDIR_BASE/usb"
BAD_USB="$TMPDIR_BASE/usb-bad"
FAKE_HOME="$TMPDIR_BASE/fake-home"
PASS_PHRASE="test-passphrase-2026"

cleanup() { rm -rf "$TMPDIR_BASE"; }
trap cleanup EXIT

# Workspace sintético con copia de los scripts reales: pack archiva su raíz.
mkdir -p "$WS/scripts" "$WS/docs" "$USB_DIR" "$BAD_USB" "$FAKE_HOME"
cp "$SCRIPTS_DIR/savia-travel.sh" "$SCRIPTS_DIR/savia-travel-ops.sh" "$WS/scripts/"
echo "# CLAUDE.md test" > "$WS/CLAUDE.md"
echo "echo test" > "$WS/scripts/test.sh"

travel() { HOME="$FAKE_HOME" bash "$WS/scripts/savia-travel.sh" "$@" </dev/null; }

echo "━━━ Test: Travel Mode ━━━"

echo -e "${BLUE}── Pack ──${NC}"
assert "pack succeeds" travel pack "$USB_DIR" "$PASS_PHRASE"
assert "encrypted archive is non-empty" test -s "$USB_DIR/savia-backup.enc"
assert "manifest created" test -s "$USB_DIR/savia-backup.manifest"

echo -e "${BLUE}── Verify ──${NC}"
assert "verify accepts the package" travel verify "$USB_DIR"

echo -e "${BLUE}── Unpack ──${NC}"
assert "wrong passphrase is rejected" rejects travel unpack "$USB_DIR" "wrong-password"
assert "unpack succeeds" travel unpack "$USB_DIR" "$PASS_PHRASE"
assert "CLAUDE.md restored with same content" cmp "$WS/CLAUDE.md" "$FAKE_HOME/claude/CLAUDE.md"
assert "scripts restored" cmp "$WS/scripts/test.sh" "$FAKE_HOME/claude/scripts/test.sh"
assert "docs dir restored" test -d "$FAKE_HOME/claude/docs"

echo -e "${BLUE}── Integrity (negative) ──${NC}"
cp "$USB_DIR/savia-backup.enc" "$USB_DIR/savia-backup.manifest" "$BAD_USB/"
printf 'x' >> "$BAD_USB/savia-backup.enc"
assert "verify rejects an altered archive" rejects travel verify "$BAD_USB"
assert "unpack rejects an altered archive" rejects travel unpack "$BAD_USB" "$PASS_PHRASE"

echo -e "${BLUE}── Extraction (negative) ──${NC}"
# Descifra bien y el hash coincide, pero dentro no hay un tar.
echo "esto no es un tar" > "$TMPDIR_BASE/payload"
openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -pass "pass:$PASS_PHRASE" \
  -in "$TMPDIR_BASE/payload" -out "$BAD_USB/savia-backup.enc"
sha256sum "$BAD_USB/savia-backup.enc" | cut -d' ' -f1 > "$BAD_USB/savia-backup.manifest"
echo "dato previo" > "$FAKE_HOME/claude/CLAUDE.md"
assert "unpack rejects an invalid tar" rejects travel unpack "$BAD_USB" "$PASS_PHRASE"
assert "previous data is untouched" grep -qx "dato previo" "$FAKE_HOME/claude/CLAUDE.md"

echo ""
echo "━━━ Results: $PASS/$TOTAL passed, $FAIL failed ━━━"
[ "$FAIL" -eq 0 ]
