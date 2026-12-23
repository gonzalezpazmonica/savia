#!/bin/bash
# savia-travel.sh — Travel Mode Core (≤150 lines)
# Minimal core dispatcher; see savia-travel-ops.sh for full implementations

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
OPS_SCRIPT="$SCRIPT_DIR/savia-travel-ops.sh"

# Source operations library if available
if [[ -f "$OPS_SCRIPT" ]]; then
  source "$OPS_SCRIPT"
fi

# Colores y logs que usa do_init (savia-travel-ops.sh)
CYAN='\033[0;36m'; NC='\033[0m'
log_info()  { echo "ℹ️  $*"; }
log_ok()    { echo "✅ $*"; }
log_warn()  { echo "⚠️  $*" >&2; }
log_error() { echo "❌ $*" >&2; }

# Temporales únicos (mktemp, 0600) que se borran siempre al salir.
TMP_FILES=()
cleanup_tmp() { [[ ${#TMP_FILES[@]} -gt 0 ]] && rm -f "${TMP_FILES[@]}"; return 0; }
trap cleanup_tmp EXIT
make_tmp() {
  local f
  f=$(mktemp "${TMPDIR:-/tmp}/savia-travel.XXXXXX") || return 1
  chmod 600 "$f"
  TMP_FILES+=("$f")
  TMP_LAST="$f"
}

# openssl con la passphrase por entorno (nunca en argv).
crypt() {  # crypt <enc|dec> <pass> <in> <out>
  local mode="$1" pass="$2" in="$3" out="$4" flag="-salt"
  [[ "$mode" == "dec" ]] && flag="-d"
  SAVIA_TRAVEL_PASS="$pass" openssl enc "$flag" -aes-256-cbc -pbkdf2 -iter 100000 \
    -pass env:SAVIA_TRAVEL_PASS -in "$in" -out "$out"
}

sha_of() { sha256sum "$1" | cut -d' ' -f1; }

# Exige archivo y manifiesto y compara el hash del archivo cifrado.
check_package() {  # check_package <src>
  local enc="$1/savia-backup.enc" man="$1/savia-backup.manifest" want got
  [[ -f "$enc" ]] || { echo "❌ Missing archive: $enc" >&2; return 1; }
  [[ -f "$man" ]] || { echo "❌ Missing manifest: $man" >&2; return 1; }
  want=$(tr -d '[:space:]' < "$man"); got=$(sha_of "$enc")
  [[ -n "$want" && "$want" == "$got" ]] || { echo "❌ Hash mismatch: $enc" >&2; return 1; }
}

# ═══════════════════════════════════════════════════════════════════════════
# Functions for each command
# ═══════════════════════════════════════════════════════════════════════════

travel_pack() {
  echo "📦 Packing workspace with encryption..."
  local dest="${1:-.}"
  local pass="${2:-}"
  [[ -z "$pass" ]] && read -s -p "Passphrase: " pass && echo
  make_tmp; local tmp="$TMP_LAST"
  tar czf "$tmp" --exclude='.git' --exclude='node_modules' \
    --exclude='.venv' --exclude='output' -C "$ROOT_DIR" . \
    || { echo "❌ tar failed" >&2; return 1; }
  crypt enc "$pass" "$tmp" "$dest/savia-backup.enc"
  sha_of "$dest/savia-backup.enc" > "$dest/savia-backup.manifest"
  echo "✅ Pack complete"
}

travel_unpack() {
  echo "📦 Unpacking workspace..."
  local src="${1:-.}"
  local pass="${2:-}"
  [[ -z "$pass" ]] && read -s -p "Passphrase: " pass && echo
  check_package "$src" || return 1
  make_tmp; local tmp="$TMP_LAST"
  crypt dec "$pass" "$src/savia-backup.enc" "$tmp" \
    || {
      echo "❌ Decryption failed"
      rm -f -- "$tmp" || echo "❌ Could not delete partial decrypted data: $tmp" >&2
      echo "The encrypted copy was not touched; you can retry."
      return 1
    }
  safe_extract "$tmp" "$HOME/claude" || return 1
  mkdir -p "$HOME/.claude" "$HOME/.pm-workspace"
  [[ -d "$HOME/claude/.claude" ]] && cp -r "$HOME/claude/.claude"/* "$HOME/.claude/" 2>/dev/null || true
  echo "✅ Unpack complete"
}

travel_verify() {
  local src="${1:-.}"
  check_package "$src" || return 1
  echo "✅ Archive: $(ls -lh "$src/savia-backup.enc" | awk '{print $5}')"
  echo "✅ Manifest hash matches"
  echo "✅ Verification complete"
}

travel_sync() {
  local usb_path="${1:-.}"
  local pass="${2:-}"
  [[ -z "$pass" ]] && read -s -p "Passphrase: " pass && echo
  echo "Syncing workspace to $usb_path ..."
  travel_pack "$usb_path" "$pass" || { echo "❌ Sync aborted: pack failed" >&2; return 1; }
  local vault="${VAULT_PATH:-$HOME/.savia/personal-vault}"
  if [[ -d "$vault/.git" ]]; then
    # Sin fichero en claro: tar -> openssl por tubería; passphrase por fd 3.
    if ! (umask 077; tar czf - -C "$(dirname "$vault")" "$(basename "$vault")" 2>/dev/null \
        | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 \
          -pass fd:3 -out "$usb_path/savia-vault.enc" 3<<<"$pass"); then
      rm -f "$usb_path/savia-vault.enc"
      echo "❌ Vault sync failed"; return 1
    fi
    echo "Vault synced to $usb_path/savia-vault.enc"
  fi
  echo "Sync complete"
}

travel_clean() {
  echo "🧹 Cleaning up..."
  rm -rf "$HOME/.claude" "$HOME/.pm-workspace" "$HOME/claude" 2>/dev/null || true
  echo "✅ Cleanup complete"
}

# ═══════════════════════════════════════════════════════════════════════════
# Dispatcher
# ═══════════════════════════════════════════════════════════════════════════

case "${1:-}" in
  pack)   shift; travel_pack "$@" ;;
  unpack) shift; travel_unpack "$@" ;;
  verify) shift; travel_verify "$@" ;;
  sync)  shift; travel_sync "$@" ;;
  init)   shift; do_init "$@" ;;
  clean)  travel_clean ;;
  *)
    cat << 'USAGE'
Travel Mode Core — Minimal Implementation
Usage: savia-travel.sh {pack|unpack|verify|init|sync|clean} [args]

Commands:
  pack DEST [PASS]       — Pack workspace to DEST/savia-backup.enc
  unpack SRC [PASS]      — Verify hash, then unpack SRC/savia-backup.enc
  verify SRC             — Verify archive + manifest hash at SRC
  init PKG               — Bootstrap from a portable package
  clean                  — Remove all Savia traces
  sync DEST [PASS]       — Pack workspace (and vault) to DEST

Dependencies: bash, tar, openssl, openssl (enc)
USAGE
    exit 1
    ;;
esac
