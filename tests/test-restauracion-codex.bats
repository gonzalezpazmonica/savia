#!/usr/bin/env bats
# Suite de restauración escrita por Codex sin ver las existentes.
# Ref: .claude/commands/backup.md (restore verifica la integridad).

set -uo pipefail

setup() {
  TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/savia-restauracion.XXXXXX")"
  export HOME="$TEST_ROOT/home"
  export TMPDIR="$TEST_ROOT/tmp"
  mkdir -p "$HOME" "$TMPDIR"
  BACKUP_SCRIPT="$BATS_TEST_DIRNAME/../scripts/backup.sh"
  TRAVEL_SCRIPT="$BATS_TEST_DIRNAME/../scripts/savia-travel-init.sh"
  PASS='inventada-codex-123'
}

teardown() { rm -rf "$TEST_ROOT"; }

encrypt_fixture() {
  openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 \
    -pass "pass:$3" -in "$1" -out "$2"
}

make_backup() {
  local fixture="$1" mode="$2" backup_dir="$HOME/.pm-workspace/backups"
  mkdir -p "$backup_dir"
  case "$mode" in
    absent) ;;
    valid|altered)
      # Como backup.sh now: rutas "./x" (ninguna versión escribió nombres sin "./").
      (cd "$fixture/data" && find . -type f ! -path ./MANIFEST.sha256 -exec sha256sum {} + > MANIFEST.sha256)
      if [ "$mode" = altered ]; then printf 'altered synthetic bytes\n' > "$fixture/data/payload.txt"; fi
      ;;
  esac
  tar czf "$TEST_ROOT/backup.tar.gz" -C "$fixture" data
  encrypt_fixture "$TEST_ROOT/backup.tar.gz" "$backup_dir/pm-backup-20990101-000000.enc" "$PASS"
}

@test "travel rechaza un archivo descifrado truncado y no anuncia éxito" {
  local usb="$TEST_ROOT/usb"
  mkdir -p "$usb"
  mkdir -p "$TEST_ROOT/source"
  printf 'contenido truncado de tar\n' > "$TEST_ROOT/source/payload.txt"
  tar czf "$TEST_ROOT/complete.tar.gz" -C "$TEST_ROOT/source" .
  head -c 16 "$TEST_ROOT/complete.tar.gz" > "$TEST_ROOT/plain"
  encrypt_fixture "$TEST_ROOT/plain" "$usb/savia-backup.enc" "$PASS"
  run bash "$TRAVEL_SCRIPT" <<< "$(printf '%s\n%s' "$usb" "$PASS")"
  [ "$status" -ne 0 ]
  [[ "$output" != *'Workspace ready'* ]]
}

@test "travel rechaza contenido descifrado que no es tar" {
  local usb="$TEST_ROOT/usb"
  mkdir -p "$usb"
  printf 'texto sintético no tar\n' > "$TEST_ROOT/plain"
  encrypt_fixture "$TEST_ROOT/plain" "$usb/savia-backup.enc" "$PASS"
  run bash "$TRAVEL_SCRIPT" <<< "$(printf '%s\n%s' "$usb" "$PASS")"
  [ "$status" -ne 0 ]
  [[ "$output" != *'Workspace ready'* ]]
}

@test "travel rechaza un tar vacío (empty) y conserva lo previo" {
  local usb="$TEST_ROOT/usb"
  mkdir -p "$usb" "$HOME/claude"
  printf 'dato previo\n' > "$HOME/claude/previo.txt"
  tar czf "$TEST_ROOT/plain" -T /dev/null
  encrypt_fixture "$TEST_ROOT/plain" "$usb/savia-backup.enc" "$PASS"
  run bash "$TRAVEL_SCRIPT" <<< "$(printf '%s\n%s' "$usb" "$PASS")"
  [ "$status" -ne 0 ]
  [[ "$output" != *'Workspace ready'* ]]
  [ "$(cat "$HOME/claude/previo.txt")" = 'dato previo' ]
}

@test "backup falla con MANIFEST.sha256 vacío (empty)" {
  mkdir -p "$TEST_ROOT/fixture/data"
  printf 'payload sintético\n' > "$TEST_ROOT/fixture/data/payload.txt"
  : > "$TEST_ROOT/fixture/data/MANIFEST.sha256"
  make_backup "$TEST_ROOT/fixture" absent
  run bash "$BACKUP_SCRIPT" restore <<< "$PASS"
  [ "$status" -ne 0 ]
  [[ "$output" != *'Integridad verificada'* ]]
}

@test "backup falla si falta MANIFEST.sha256" {
  mkdir -p "$TEST_ROOT/fixture/data"
  printf 'payload sintético\n' > "$TEST_ROOT/fixture/data/payload.txt"
  make_backup "$TEST_ROOT/fixture" absent
  run bash "$BACKUP_SCRIPT" restore <<< "$PASS"
  [ "$status" -ne 0 ]
  [[ "$output" == *'MANIFEST.sha256'* ]]
}

@test "backup falla y nombra el fichero alterado" {
  mkdir -p "$TEST_ROOT/fixture/data"
  printf 'bytes originales\n' > "$TEST_ROOT/fixture/data/payload.txt"
  make_backup "$TEST_ROOT/fixture" altered
  run bash "$BACKUP_SCRIPT" restore <<< "$PASS"
  [ "$status" -ne 0 ]
  [[ "$output" == *'payload.txt'* ]]
}

@test "backup íntegro restaura exactamente los mismos bytes" {
  mkdir -p "$TEST_ROOT/fixture/data"
  printf '\000bytes\377 de prueba\n' > "$TEST_ROOT/fixture/data/payload.txt"
  make_backup "$TEST_ROOT/fixture" valid
  run bash "$BACKUP_SCRIPT" restore <<< "$PASS"
  [ "$status" -eq 0 ]
  local restored
  restored=$(find "$HOME/.pm-workspace/backups" -path '*/data/payload.txt' -type f | head -1)
  [ -n "$restored" ]
  cmp "$TEST_ROOT/fixture/data/payload.txt" "$restored"
}

@test "travel con contraseña incorrecta falla antes de crear destino" {
  local usb="$TEST_ROOT/usb"
  mkdir -p "$usb" "$TEST_ROOT/source/.claude"
  printf 'payload sintético\n' > "$TEST_ROOT/source/payload.txt"
  tar czf "$TEST_ROOT/travel.tar.gz" -C "$TEST_ROOT/source" .
  encrypt_fixture "$TEST_ROOT/travel.tar.gz" "$usb/savia-backup.enc" "$PASS"
  run bash "$TRAVEL_SCRIPT" <<< "$(printf '%s\n%s' "$usb" "$PASS-incorrecta")"
  [ "$status" -ne 0 ]
  [ ! -e "$HOME/claude" ]
}
