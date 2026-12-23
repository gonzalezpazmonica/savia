#!/usr/bin/env bats
# Una restauración rota no puede anunciarse como buena:
# savia-travel-init.sh, savia-travel.sh unpack y backup.sh restore.
# Todo en un HOME temporal, con datos sintéticos y contraseñas inventadas.

ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
PW="clave-inventada-123"

setup() {
  T="$(mktemp -d "${TMPDIR:-/tmp}/rest.XXXXXX")"
  export HOME="$T/home"
  export TMPDIR="$T/tmp"
  export PM_WORKSPACE_ROOT="$T/ws"
  mkdir -p "$HOME" "$TMPDIR" "$T/usb" "$T/ws" "$T/src/pkg"
  BK="$HOME/.pm-workspace/backups"
}

teardown() { rm -rf "$T"; }

enc() {  # enc <in> <out>
  openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -pass "pass:$PW" -in "$1" -out "$2"
}

# Paquete de Travel: good | truncated | garbage
make_package() {
  echo "contenido nuevo" > "$T/src/pkg/a.txt"
  head -c 200000 /dev/urandom > "$T/src/pkg/b.bin"
  tar czf "$T/good.tar.gz" -C "$T/src/pkg" ./a.txt ./b.bin
  case "$1" in
    good)      cp "$T/good.tar.gz" "$T/payload" ;;
    truncated) head -c 100000 "$T/good.tar.gz" > "$T/payload" ;;
    garbage)   echo "esto no es un tar" > "$T/payload" ;;
  esac
  enc "$T/payload" "$T/usb/savia-backup.enc"
  sha256sum "$T/usb/savia-backup.enc" | cut -d' ' -f1 > "$T/usb/savia-backup.manifest"
}

previous_data() {
  mkdir -p "$HOME/claude"
  echo "dato previo" > "$HOME/claude/a.txt"
}

run_init() {
  run bash "$ROOT/scripts/savia-travel-init.sh" <<< "$T/usb
$PW"
}

# ── savia-travel-init.sh ────────────────────────────────────────────

@test "travel init: paquete correcto extrae y sale con 0" {
  make_package good
  run_init
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Workspace ready"* ]]
  [ "$(cat "$HOME/claude/a.txt")" = "contenido nuevo" ]
}

@test "travel init: tar truncado falla, no anuncia éxito y conserva lo previo" {
  make_package truncated
  previous_data
  run_init
  [ "$status" -ne 0 ]
  [[ "$output" != *"Workspace ready"* ]]
  [ "$(cat "$HOME/claude/a.txt")" = "dato previo" ]
  [ ! -e "$HOME/claude/b.bin" ]
}

@test "travel init: contenido que no es un tar falla y conserva lo previo" {
  make_package garbage
  previous_data
  run_init
  [ "$status" -ne 0 ]
  [[ "$output" != *"Workspace ready"* ]]
  [ "$(cat "$HOME/claude/a.txt")" = "dato previo" ]
}

# ── savia-travel.sh unpack ──────────────────────────────────────────

@test "travel unpack: tar truncado falla y conserva lo previo" {
  make_package truncated
  previous_data
  run bash "$ROOT/scripts/savia-travel.sh" unpack "$T/usb" "$PW"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Unpack complete"* ]]
  [ "$(cat "$HOME/claude/a.txt")" = "dato previo" ]
  [ ! -e "$HOME/claude/b.bin" ]
}

@test "travel: el test del área ejercita el script real y pasa" {
  run bash "$ROOT/scripts/test-savia-travel.sh"
  [ "$status" -eq 0 ]
  grep -q 'savia-travel.sh' "$ROOT/scripts/test-savia-travel.sh"
}

# ── backup.sh restore ───────────────────────────────────────────────

payload() {
  mkdir -p "$T/pl/data/perfil"
  echo "uno" > "$T/pl/data/uno.txt"
  echo "dos" > "$T/pl/data/perfil/dos con espacio.txt"
}

new_manifest() {
  (cd "$T/pl/data" && find . -type f ! -path ./MANIFEST.sha256 -exec sha256sum {} \; > ../m)
  cp "$T/pl/m" "$T/pl/data/MANIFEST.sha256"
}

# Formato anterior: rutas absolutas del staging y el manifiesto listándose.
legacy_manifest() {
  (cd "$T/pl/data" && find . -type f ! -path ./MANIFEST.sha256 -exec sha256sum {} \;) |
    sed "s|  \./|  /home/otra/.pm-workspace/backups/staging-4242/data/|" > "$T/pl/m"
  echo "$(sha256sum < /dev/null | cut -d' ' -f1)  /home/otra/.pm-workspace/backups/staging-4242/data/MANIFEST.sha256" >> "$T/pl/m"
  cp "$T/pl/m" "$T/pl/data/MANIFEST.sha256"
}

pack_backup() {
  mkdir -p "$BK"
  tar czf "$T/pl.tar.gz" -C "$T/pl" data
  enc "$T/pl.tar.gz" "$BK/pm-backup-20260101-000000.enc"
}

run_restore() { run bash "$ROOT/scripts/backup.sh" restore <<< "${1:-$PW}"; }

restored() { find "$BK" -type f -path "*/restore-*/data/$1"; }

assert_rejected() {
  [ "$status" -ne 0 ]
  [[ "$output" != *"Ficheros restaurados"* ]]
  [[ "$output" != *"Integridad verificada"* ]]
  [ -n "$(restored uno.txt)" ]
}

@test "backup restore: copia íntegra se restaura" {
  payload; new_manifest; pack_backup
  run_restore
  [ "$status" -eq 0 ]
  [[ "$output" == *"Integridad verificada"* ]]
  [[ "$output" == *"Ficheros restaurados"* ]]
}

@test "backup restore: sin MANIFEST.sha256 falla y conserva lo descifrado" {
  payload; pack_backup
  run_restore
  assert_rejected
  [[ "$output" == *"MANIFEST.sha256"* ]]
}

@test "backup restore: fichero alterado falla y lo nombra" {
  payload; new_manifest
  echo "alterado" > "$T/pl/data/perfil/dos con espacio.txt"
  pack_backup
  run_restore
  assert_rejected
  [[ "$output" == *"perfil/dos con espacio.txt"* ]]
}

@test "backup restore: fichero ausente falla y lo nombra" {
  payload; new_manifest
  mv "$T/pl/data/perfil/dos con espacio.txt" "$T/fuera"
  pack_backup
  run_restore
  assert_rejected
  [[ "$output" == *"perfil/dos con espacio.txt"* ]]
}

@test "backup restore: fichero que no está en el manifiesto falla y lo nombra" {
  payload; new_manifest
  echo "colado" > "$T/pl/data/colado.txt"
  pack_backup
  run_restore
  assert_rejected
  [[ "$output" == *"colado.txt"* ]]
}

@test "backup restore: manifiesto vacío falla" {
  payload; : > "$T/pl/data/MANIFEST.sha256"; pack_backup
  run_restore
  assert_rejected
}

@test "backup restore: formato anterior (rutas del staging) se verifica" {
  payload; legacy_manifest; pack_backup
  run_restore
  [ "$status" -eq 0 ]
  [[ "$output" == *"Integridad verificada"* ]]
}

@test "backup restore: formato anterior alterado falla y lo nombra" {
  payload; legacy_manifest
  echo "alterado" > "$T/pl/data/uno.txt"
  pack_backup
  run_restore
  assert_rejected
  [[ "$output" == *"uno.txt"* ]]
}

@test "backup restore: passphrase incorrecta devuelve error" {
  payload; new_manifest; pack_backup
  run_restore "otra-clave-inventada"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Ficheros restaurados"* ]]
}

@test "backup: now y restore reales verifican la integridad (ida y vuelta)" {
  echo "nota sintética" > "$PM_WORKSPACE_ROOT/CLAUDE.local.md"
  run bash "$ROOT/scripts/backup.sh" now <<< "$PW
$PW"
  [ "$status" -eq 0 ]
  run_restore
  [ "$status" -eq 0 ]
  [[ "$output" == *"Integridad verificada"* ]]
}
