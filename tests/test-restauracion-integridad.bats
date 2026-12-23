#!/usr/bin/env bats
# Una restauración rota no puede anunciarse como buena:
# savia-travel-init.sh, savia-travel.sh unpack y backup.sh restore.
# Todo en un HOME temporal, con datos sintéticos y contraseñas inventadas.
# Ref: .claude/commands/backup.md (restore verifica la integridad).

set -uo pipefail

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

# Paquete de Travel: good | truncated | garbage | empty
make_package() {
  echo "contenido nuevo" > "$T/src/pkg/a.txt"
  head -c 200000 /dev/urandom > "$T/src/pkg/b.bin"
  tar czf "$T/good.tar.gz" -C "$T/src/pkg" ./a.txt ./b.bin
  case "$1" in
    good)      cp "$T/good.tar.gz" "$T/payload" ;;
    truncated) head -c 100000 "$T/good.tar.gz" > "$T/payload" ;;
    garbage)   echo "esto no es un tar" > "$T/payload" ;;
    empty)     tar czf "$T/payload" -T /dev/null ;;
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

@test "travel unpack: tar vacío (empty) falla, no anuncia éxito y conserva lo previo" {
  make_package empty
  previous_data
  run bash "$ROOT/scripts/savia-travel.sh" unpack "$T/usb" "$PW"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Unpack complete"* ]]
  [[ "$output" == *"was not modified"* ]]
  [ "$(cat "$HOME/claude/a.txt")" = "dato previo" ]
}

@test "travel unpack: fallo a mitad de extracción avisa de que el destino puede estar incompleto" {
  mkdir -p "$HOME/claude/z/ocupado"
  echo "nuevo" > "$T/src/pkg/a.txt"
  echo "choca" > "$T/src/pkg/z"
  tar czf "$T/payload" -C "$T/src/pkg" ./a.txt ./z
  enc "$T/payload" "$T/usb/savia-backup.enc"
  sha256sum "$T/usb/savia-backup.enc" | cut -d' ' -f1 > "$T/usb/savia-backup.manifest"
  run bash "$ROOT/scripts/savia-travel.sh" unpack "$T/usb" "$PW"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Unpack complete"* ]]
  [[ "$output" == *"may be incomplete"* ]]
  [[ "$output" != *"was not modified"* ]]
  [ ! -e "$HOME/claude/a.txt" ]
  [ -d "$HOME/claude/z/ocupado" ]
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

# Casos límite de la traducción del manifiesto.
add_file() {  # add_file <ruta relativa a data>
  mkdir -p "$(dirname "$T/pl/data/$1")"
  echo "contenido" > "$T/pl/data/$1"
}

assert_accepted() {
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Integridad verificada"* ]]
}

@test "backup restore: ruta propia x/staging-2/data no se reescribe (boundary)" {
  payload; add_file "x/staging-2/data/f"; new_manifest; pack_backup
  run_restore
  assert_accepted
}

@test "backup restore: carpeta staging- con zero dígitos no se reescribe" {
  payload; add_file "x/staging-/data/f"; new_manifest; pack_backup
  run_restore
  assert_accepted
}

@test "backup restore: formato anterior con un staging-2/data propio se verifica" {
  payload; add_file "x/staging-2/data/f"; legacy_manifest; pack_backup
  run_restore
  assert_accepted
}

@test "backup restore: nombre con barra invertida (sha256sum lo escapa) se verifica" {
  payload; add_file 'a\b.txt'; new_manifest; pack_backup
  run_restore
  assert_accepted
}

@test "backup restore: nombre con barra invertida alterado falla y lo nombra" {
  payload; add_file 'a\b.txt'; new_manifest
  echo "alterado" > "$T/pl/data/a\b.txt"
  pack_backup
  run_restore
  assert_rejected
  [[ "$output" == *'a\'*'b.txt'* ]]
}

@test "backup restore: .enc truncado de una copia large no deja lo parcial" {
  payload
  head -c 2000000 /dev/urandom > "$T/pl/data/grande.bin"
  new_manifest; pack_backup
  truncate_backup
  run_restore
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Ficheros restaurados"* ]]
  [ -z "$(find "$BK" -maxdepth 1 -name 'restore-*')" ]
  [ -z "$(find "$BK" -type f ! -name '*.enc' ! -name 'backup-config')" ]
  [[ "$output" == *"Borrados los datos parciales"* ]]
  [[ "$output" == *"puedes reintentar"* ]]
  cmp "$T/cortado" "$enc_file"
}

# ── Fallo a mitad del descifrado: se borra solo lo de esta ejecución ──

# Deja el .enc cortado a la mitad y comprueba que de él salen ficheros parciales.
truncate_backup() {
  enc_file="$BK/pm-backup-20260101-000000.enc"
  head -c 1000000 "$enc_file" > "$T/cortado"
  cp "$T/cortado" "$enc_file"
  mkdir -p "$T/control"
  openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 -pass "pass:$PW" -in "$enc_file" 2>/dev/null |
    tar xzf - -C "$T/control" 2>/dev/null || true
  [ -n "$(find "$T/control" -type f)" ]
}

# Copia cuyo tar lleva primero un enlace simbólico y después un fichero large.
pack_backup_with_link() {  # pack_backup_with_link <destino del enlace>
  payload
  ln -s "$1" "$T/pl/data/enlace"
  head -c 2000000 /dev/urandom > "$T/pl/data/grande.bin"
  mkdir -p "$BK"
  tar czf "$T/pl.tar.gz" -C "$T/pl" data/enlace data/uno.txt data/grande.bin
  enc "$T/pl.tar.gz" "$BK/pm-backup-20260101-000000.enc"
}

@test "backup restore: el borrado no sigue enlaces simbólicos de lo parcial" {
  mkdir -p "$T/fuera"
  echo "ajeno" > "$T/fuera/ajeno.txt"
  pack_backup_with_link "$T/fuera"
  truncate_backup
  [ -L "$T/control/data/enlace" ]
  run_restore
  echo "$output"
  [ "$status" -ne 0 ]
  [ -z "$(find "$BK" -maxdepth 1 -name 'restore-*')" ]
  [ "$(cat "$T/fuera/ajeno.txt")" = "ajeno" ]
  cmp "$T/cortado" "$enc_file"
}

@test "backup restore: lo que ya había junto a las copias sobrevive al borrado" {
  payload
  head -c 2000000 /dev/urandom > "$T/pl/data/grande.bin"
  new_manifest; pack_backup
  truncate_backup
  mkdir -p "$BK/restore-anterior/data"
  echo "de otra ejecución" > "$BK/restore-anterior/data/previo.txt"
  echo "ajeno" > "$BK/notas.txt"
  run_restore
  [ "$status" -ne 0 ]
  [ "$(find "$BK" -maxdepth 1 -name 'restore-*')" = "$BK/restore-anterior" ]
  [ "$(cat "$BK/restore-anterior/data/previo.txt")" = "de otra ejecución" ]
  [ "$(cat "$BK/notas.txt")" = "ajeno" ]
}

@test "backup restore: passphrase incorrecta no deja directorio y la copia queda intacta" {
  payload; new_manifest; pack_backup
  cp "$BK/pm-backup-20260101-000000.enc" "$T/original"
  run_restore "otra-clave-inventada"
  [ "$status" -ne 0 ]
  [ -z "$(find "$BK" -maxdepth 1 -name 'restore-*')" ]
  [[ "$output" == *"puedes reintentar"* ]]
  cmp "$T/original" "$BK/pm-backup-20260101-000000.enc"
}

@test "backup restore: si el borrado de lo parcial falla, lo dice y sale con error" {
  payload
  head -c 2000000 /dev/urandom > "$T/pl/data/grande.bin"
  new_manifest; pack_backup
  truncate_backup
  mkdir -p "$T/shim"
  printf '#!/bin/sh\nexit 1\n' > "$T/shim/python3"
  chmod +x "$T/shim/python3"
  PATH="$T/shim:$PATH" run_restore
  echo "$output"
  [ "$status" -ne 0 ]
  dir="$(find "$BK" -maxdepth 1 -type d -name 'restore-*')"
  [ -n "$(find "$dir" -type f)" ]
  [[ "$output" == *"No se pudieron borrar"*"$dir"* ]]
  [[ "$output" != *"Borrados los datos parciales"* ]]
  cmp "$T/cortado" "$enc_file"
}

# Paquete de Travel a partir de $T/src/pkg con los miembros dados, en ese orden.
travel_package() {  # travel_package <miembro...>
  tar czf "$T/payload" -C "$T/src/pkg" --no-recursion "$@"
  enc "$T/payload" "$T/usb/savia-backup.enc"
  sha256sum "$T/usb/savia-backup.enc" | cut -d' ' -f1 > "$T/usb/savia-backup.manifest"
  cp "$T/usb/savia-backup.enc" "$T/original"
}

run_unpack() { run bash "$ROOT/scripts/savia-travel.sh" unpack "$T/usb" "${1:-$PW}"; }

assert_unpack_failed() {
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Unpack complete"* ]]
  [[ "$output" == *"you can retry"* ]]
  cmp "$T/original" "$T/usb/savia-backup.enc"
}

# El miembro z choca con un directorio ocupado: la extracción falla al final.
conflict_z() {
  echo "choca" > "$T/src/pkg/z"
  mkdir -p "$HOME/claude/z/ocupado"
}

@test "travel unpack: borra lo creado y respeta lo que ya había en el destino" {
  mkdir -p "$T/src/pkg/nuevo/hondo" "$T/src/pkg/vacio"
  echo "nuevo" > "$T/src/pkg/a.txt"
  echo "nuevo" > "$T/src/pkg/nuevo/hondo/con espacio ñ.txt"
  echo "nuevo" > "$T/src/pkg/vacio/b.txt"
  conflict_z
  travel_package ./a.txt ./nuevo/ ./nuevo/hondo/ "./nuevo/hondo/con espacio ñ.txt" ./vacio/b.txt ./z
  mkdir -p "$HOME/claude/vacio" "$HOME/claude/propio"
  echo "ajeno" > "$HOME/claude/propio/mio.txt"
  run_unpack
  assert_unpack_failed
  [[ "$output" == *"files created by this run were deleted"* ]]
  [ ! -e "$HOME/claude/a.txt" ]
  [ ! -e "$HOME/claude/nuevo" ]
  [ ! -e "$HOME/claude/vacio/b.txt" ]
  [ -d "$HOME/claude/vacio" ]
  [ -d "$HOME/claude/z/ocupado" ]
  [ "$(cat "$HOME/claude/propio/mio.txt")" = "ajeno" ]
}

@test "travel unpack: un destino que no existía no queda tras el fallo" {
  echo "nuevo" > "$T/src/pkg/a.txt"
  travel_package ./a.txt
  mkdir -p "$T/shim"
  # tar real y después error, como un disco lleno a mitad.
  printf '#!/bin/sh\n%s "$@"; rc=$?\ncase "$1" in x*) exit 2 ;; esac\nexit $rc\n' "$(command -v tar)" > "$T/shim/tar"
  chmod +x "$T/shim/tar"
  PATH="$T/shim:$PATH" run_unpack
  assert_unpack_failed
  [ ! -e "$HOME/claude" ]
}

@test "travel unpack: enlaces del destino ni se borran ni se sigue borrando tras ellos" {
  mkdir -p "$T/src/pkg/enlace" "$T/fuera" "$HOME/claude"
  echo "ajeno" > "$T/fuera/ajeno.txt"
  ln -s "$T/fuera" "$HOME/claude/enlace"
  ln -s "$T/fuera/ajeno.txt" "$HOME/claude/suelto"
  echo "nuevo" > "$T/src/pkg/enlace/colado.txt"
  echo "nuevo" > "$T/src/pkg/a.txt"
  conflict_z
  travel_package ./a.txt ./enlace/colado.txt ./z
  run_unpack
  assert_unpack_failed
  [ -L "$HOME/claude/enlace" ]
  [ -L "$HOME/claude/suelto" ]
  [ "$(cat "$T/fuera/ajeno.txt")" = "ajeno" ]
  [ ! -e "$HOME/claude/a.txt" ]
  [ "$(ls -A "$T/fuera")" = "ajeno.txt" ]
}

@test "travel unpack: lo escrito fuera a través de un enlace no se borra, se dice" {
  mkdir -p "$T/src/pkg/enlace" "$T/fuera" "$HOME/claude" "$T/shim"
  ln -s "$T/fuera" "$HOME/claude/enlace"
  echo "nuevo" > "$T/src/pkg/enlace/colado.txt"
  travel_package ./enlace/colado.txt
  # Un tar antiguo sigue el enlace; se imita: escribe a través de él y falla.
  printf '#!/bin/sh\ncase "$1" in x*) echo parcial > "%s"; exit 2 ;; esac\nexec %s "$@"\n' \
    "$HOME/claude/enlace/colado.txt" "$(command -v tar)" > "$T/shim/tar"
  chmod +x "$T/shim/tar"
  PATH="$T/shim:$PATH" run_unpack
  assert_unpack_failed
  [ -L "$HOME/claude/enlace" ]
  [ "$(cat "$T/fuera/colado.txt")" = "parcial" ]
  [[ "$output" == *"Written through a symlink, not deleted"*"colado.txt"* ]]
  [[ "$output" != *"files created by this run were deleted"* ]]
}

@test "travel unpack: enlace del destino sustituido por el paquete no deja parciales" {
  mkdir -p "$T/src/pkg/enlace" "$T/fuera" "$HOME/claude"
  echo "previo" > "$T/fuera/igual.txt"
  ln -s "$T/fuera" "$HOME/claude/enlace"
  echo "nuevo" > "$T/src/pkg/enlace/igual.txt"
  conflict_z
  travel_package ./enlace/ ./enlace/igual.txt ./z
  run_unpack
  assert_unpack_failed
  [ ! -e "$HOME/claude/enlace/igual.txt" ]
  [ "$(cat "$T/fuera/igual.txt")" = "previo" ]
}

@test "travel unpack: si el borrado falla, lo dice y sale con error" {
  echo "nuevo" > "$T/src/pkg/a.txt"
  conflict_z
  travel_package ./a.txt ./z
  mkdir -p "$T/shim"
  printf '#!/bin/sh\ncase "$*" in *"%s"/*) exit 1 ;; esac\nexec %s "$@"\n' \
    "$HOME/claude" "$(command -v rm)" > "$T/shim/rm"
  chmod +x "$T/shim/rm"
  PATH="$T/shim:$PATH" run_unpack
  assert_unpack_failed
  [ -e "$HOME/claude/a.txt" ]
  [[ "$output" == *"Could not delete: $HOME/claude/a.txt"* ]]
  [[ "$output" == *"could NOT be deleted"* ]]
}

@test "travel unpack: descifrado cortado no deja temporales ni destino" {
  head -c 200000 /dev/urandom > "$T/src/pkg/b.bin"
  travel_package ./b.bin
  head -c 100001 "$T/original" > "$T/usb/savia-backup.enc"
  cp "$T/usb/savia-backup.enc" "$T/original"
  sha256sum "$T/usb/savia-backup.enc" | cut -d' ' -f1 > "$T/usb/savia-backup.manifest"
  run_unpack
  assert_unpack_failed
  [ ! -e "$HOME/claude" ]
  [ -z "$(find "$TMPDIR" -name 'savia-travel.*')" ]
}

@test "backup restore: un enlace simbólico sobrante se avisa y no rechaza la copia" {
  payload; new_manifest
  ln -s /nonexistent "$T/pl/data/perfil/enlace colado"
  pack_backup
  run_restore
  assert_accepted
  [[ "$output" == *"Enlaces simbólicos"* ]]
  [[ "$output" == *"perfil/enlace colado"* ]]
}

@test "backup restore: sin enlaces simbólicos no hay aviso (zero)" {
  payload; new_manifest; pack_backup
  run_restore
  assert_accepted
  [[ "$output" != *"Enlaces simbólicos"* ]]
}

# ── Portabilidad: tar y realpath que no son de GNU ──────────────────

# Como en macOS/BusyBox: tar sin --quoting-style.
shim_tar_bsd() {
  mkdir -p "$T/shim"
  printf '#!/bin/sh\nfor a in "$@"; do case "$a" in --quoting-style*) echo "tar: unrecognized option" >&2; exit 1 ;; esac; done\nexec %s "$@"\n' \
    "$(command -v tar)" > "$T/shim/tar"
  chmod +x "$T/shim/tar"
}

# Como en macOS: realpath sin -m ni -e.
shim_realpath_bsd() {
  mkdir -p "$T/shim"
  printf '#!/bin/sh\nfor a in "$@"; do case "$a" in --) break ;; -*) echo "realpath: illegal option" >&2; exit 1 ;; esac; done\nexec %s "$@"\n' \
    "$(command -v realpath)" > "$T/shim/realpath"
  chmod +x "$T/shim/realpath"
}

@test "travel unpack: con un tar que no es GNU, un paquete válido se restaura" {
  make_package good
  previous_data
  shim_tar_bsd
  PATH="$T/shim:$PATH" run_unpack
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/claude/a.txt")" = "contenido nuevo" ]
}

@test "travel unpack: con un realpath sin -m ni -e, un paquete válido se restaura" {
  make_package good
  previous_data
  shim_realpath_bsd
  PATH="$T/shim:$PATH" run_unpack
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/claude/a.txt")" = "contenido nuevo" ]
}

@test "travel unpack: sin GNU, el fallo sigue borrando lo creado (nombres simples)" {
  echo "nuevo" > "$T/src/pkg/a.txt"
  conflict_z
  travel_package ./a.txt ./z
  shim_tar_bsd; shim_realpath_bsd
  PATH="$T/shim:$PATH" run_unpack
  assert_unpack_failed
  [ ! -e "$HOME/claude/a.txt" ]
  [[ "$output" == *"files created by this run were deleted"* ]]
}

@test "travel unpack: sin GNU, un nombre que el listado altera no se da por borrado" {
  echo "nuevo" > "$T/src/pkg/año.txt"
  conflict_z
  travel_package ./año.txt ./z
  shim_tar_bsd
  LC_ALL=C PATH="$T/shim:$PATH" run_unpack
  assert_unpack_failed
  [[ "$output" != *"files created by this run were deleted"* ]]
  [[ "$output" == *"partial files may remain"* ]]
}

# BusyBox: sin --quoting-style y con los nombres en crudo, saltos incluidos.
shim_tar_busybox() {
  mkdir -p "$T/shim"
  printf '#!/bin/sh\nfor a in "$@"; do case "$a" in --quoting-style*) echo "tar: unrecognized option" >&2; exit 1 ;; esac; done\ncase "$1" in -t*) exec %s --quoting-style=literal "$@" ;; esac\nexec %s "$@"\n' \
    "$(command -v tar)" "$(command -v tar)" > "$T/shim/tar"
  chmod +x "$T/shim/tar"
}

@test "travel unpack: sin GNU y con nombres en crudo, un salto de línea no se da por borrado" {
  local raro=$'sal\nto'
  echo "nuevo" > "$T/src/pkg/$raro"
  conflict_z
  travel_package "./$raro" ./z
  shim_tar_busybox
  PATH="$T/shim:$PATH" run_unpack
  assert_unpack_failed
  [[ "$output" != *"files created by this run were deleted"* ]]
  [[ "$output" == *"partial files may remain"* ]]
}

@test "travel unpack: sin GNU y en crudo, salto al final del último nombre (boundary)" {
  local raro=$'fin\n'
  echo "nuevo" > "$T/src/pkg/$raro"
  conflict_z
  travel_package ./z "./$raro"
  shim_tar_busybox
  PATH="$T/shim:$PATH" run_unpack
  assert_unpack_failed
  [[ "$output" != *"files created by this run were deleted"* ]]
}

@test "travel unpack: no lanza realpath por cada ruta que ya existe" {
  local i members=()
  mkdir -p "$HOME/claude" "$T/shim"
  for i in $(seq 1 20); do
    echo "nuevo" > "$T/src/pkg/f$i"; members+=("./f$i")
    echo "previo" > "$HOME/claude/f$i"
  done
  travel_package "${members[@]}"
  printf '#!/bin/sh\necho x >> "%s"\nexec %s "$@"\n' "$T/llamadas" "$(command -v realpath)" > "$T/shim/realpath"
  chmod +x "$T/shim/realpath"
  PATH="$T/shim:$PATH" run_unpack
  [ "$status" -eq 0 ]
  [ ! -e "$T/llamadas" ]
}

@test "travel unpack: no usa arrays asociativos (bash 3.2 de macOS)" {
  run grep -nE '(local|declare|typeset) +-[a-zA-Z]*A' "$ROOT/scripts/savia-travel-ops.sh"
  [ "$status" -eq 1 ]
}

# ── Nombres que el listado no puede representar ─────────────────────

@test "travel unpack: un nombre con salto de línea no se anuncia como borrado" {
  local raro=$'sal\nto'
  echo "nuevo" > "$T/src/pkg/$raro"
  conflict_z
  travel_package "./$raro" ./z
  run_unpack
  assert_unpack_failed
  [[ "$output" != *"files created by this run were deleted"* ]]
  [[ "$output" == *"partial files may remain"* ]]
}

@test "travel unpack: un salto de línea al final del último nombre tampoco (boundary)" {
  local raro=$'fin\n'
  echo "nuevo" > "$T/src/pkg/$raro"
  conflict_z
  travel_package ./z "./$raro"
  run_unpack
  assert_unpack_failed
  [[ "$output" != *"files created by this run were deleted"* ]]
}

@test "travel unpack: un miembro con // no se anuncia como borrado" {
  mkdir -p "$T/src/pkg/d"
  echo "nuevo" > "$T/src/pkg/d/f"
  conflict_z
  travel_package ./d//f ./z
  tar tzf "$T/payload" | grep -q '//'
  run_unpack
  assert_unpack_failed
  [[ "$output" != *"files created by this run were deleted"* ]]
}

# ── Interrupción a mitad del descifrado ─────────────────────────────

# tar real y después una señal a backup.sh, con los datos ya en claro.
interrupt_restore() {  # interrupt_restore <señal>
  payload; new_manifest; pack_backup
  cp "$BK/pm-backup-20260101-000000.enc" "$T/original"
  mkdir -p "$T/shim"
  printf '#!/bin/sh\n%s "$@"; rc=$?\ncase "$1" in x*) kill -%s "$PPID" ;; esac\nexit $rc\n' \
    "$(command -v tar)" "$1" > "$T/shim/tar"
  chmod +x "$T/shim/tar"
  PATH="$T/shim:$PATH" run_restore
  echo "$output"
}

assert_nothing_in_clear() {
  [ -z "$(find "$BK" -maxdepth 1 -name 'restore-*')" ]
  [[ "$output" == *"Borrados los datos parciales"* ]]
  [[ "$output" != *"Ficheros restaurados"* ]]
  cmp "$T/original" "$BK/pm-backup-20260101-000000.enc"
}

@test "backup restore: SIGTERM durante el descifrado no deja datos en claro" {
  interrupt_restore TERM
  [ "$status" -eq 143 ]
  assert_nothing_in_clear
}

@test "backup restore: SIGHUP durante el descifrado no deja datos en claro" {
  interrupt_restore HUP
  [ "$status" -eq 129 ]
  assert_nothing_in_clear
}

# ── savia-travel-init.sh: mismo criterio que unpack ─────────────────

@test "travel init: si la extracción definitiva falla, borra lo creado" {
  echo "nuevo" > "$T/src/pkg/a.txt"
  conflict_z
  travel_package ./a.txt ./z
  run_init
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Workspace ready"* ]]
  [ ! -e "$HOME/claude/a.txt" ]
  [ -d "$HOME/claude/z/ocupado" ]
  [[ "$output" == *"files created by this run were deleted"* ]]
  cmp "$T/original" "$T/usb/savia-backup.enc"
}

@test "travel init: copiado solo, sin la librería, sigue avisando de lo incompleto" {
  echo "nuevo" > "$T/src/pkg/a.txt"
  conflict_z
  travel_package ./a.txt ./z
  cp "$ROOT/scripts/savia-travel-init.sh" "$T/solo.sh"
  run bash "$T/solo.sh" <<< "$T/usb
$PW"
  [ "$status" -ne 0 ]
  [[ "$output" == *"may be incomplete"* ]]
}

# Corte por señal a mitad de extracción: la recibe todo el grupo, como Ctrl-C.
@test "unpack interrumpido a mitad de tar borra solo lo parcial que creó" {
  local real sig d
  real="$(command -v tar)"
  for sig in INT TERM HUP; do
    d="$BATS_TEST_TMPDIR/corte-$sig"
    mkdir -p "$d/src" "$d/pkg" "$d/home/claude" "$d/bin"
    echo nuevo > "$d/src/new.txt"
    echo intacto > "$d/home/claude/keep.txt"
    "$real" czf "$d/plain.tgz" -C "$d/src" .
    openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -pass pass:fixture \
      -in "$d/plain.tgz" -out "$d/pkg/savia-backup.enc"
    sha256sum "$d/pkg/savia-backup.enc" | cut -d' ' -f1 > "$d/pkg/savia-backup.manifest"
    printf '#!/bin/sh\ncase "$1" in xzf) printf parcial > "$HOME/claude/new.txt"; kill -%s 0; exit 23 ;; *) exec "%s" "$@" ;; esac\n' \
      "$sig" "$real" > "$d/bin/tar"
    chmod +x "$d/bin/tar"

    # Grupo propio para no señalar a bats, que además puede lanzar con INT ignorada.
    run env HOME="$d/home" PATH="$d/bin:$PATH" python3 -c \
      'import os,signal,sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.setpgrp(); os.execvp("bash", ["bash"] + sys.argv[1:])' \
      "$BATS_TEST_DIRNAME/../scripts/savia-travel.sh" unpack "$d/pkg" fixture

    [ "$status" -ne 0 ]
    [ "$(cat "$d/home/claude/keep.txt")" = "intacto" ]
    [ ! -e "$d/home/claude/new.txt" ]
  done
}
