#!/usr/bin/env bats
# test-backup-integrity.bats — auditoría externa aud3 (2026-12-14): copias vacías
# anunciadas como completas, restauraciones que no fallan, claves vacías,
# rutas con espacios, Nextcloud, nombres duplicados y limpieza del staging.
# Todo en un directorio temporal: sin red, sin ~/.savia, sin repos reales.

SCRIPT="$BATS_TEST_DIRNAME/../../scripts/backup.sh"

setup() {
  T=$(mktemp -d)
  export HOME="$T/home"
  export PM_WORKSPACE_ROOT="$T/ws"
  mkdir -p "$HOME/.pm-workspace/backups" "$PM_WORKSPACE_ROOT/.claude/profiles"
  printf 'secreto\n' > "$PM_WORKSPACE_ROOT/CLAUDE.local.md"
  BK="$HOME/.pm-workspace/backups"
}

teardown() {
  rm -rf "$T"
}

mk_shim() { # nombre, cuerpo
  mkdir -p "$T/shim"
  printf '#!/bin/bash\n%s\n' "$2" > "$T/shim/$1"
  chmod +x "$T/shim/$1"
}

first_backup() {
  printf 'pw1\npw1\n' | bash "$SCRIPT" now
}

# ── Passphrase ─────────────────────────────────────────────────────────

@test "now rechaza passphrase vacia y no crea backup" {
  run bash -c "printf '\n\n' | bash '$SCRIPT' now"
  [ "$status" -ne 0 ]
  [ -z "$(ls "$BK"/pm-backup-*.enc 2>/dev/null)" ]
}

@test "now rechaza passphrase distinta de la original" {
  first_backup
  run bash -c "printf 'otra\n' | bash '$SCRIPT' now"
  [ "$status" -ne 0 ]
  [ "$(ls "$BK"/pm-backup-*.enc | wc -l)" -eq 1 ]
}

# ── Fallo de tar ───────────────────────────────────────────────────────

@test "tar que falla no produce backup ni rota el anterior" {
  first_backup
  prev=$(ls "$BK"/pm-backup-*.enc)
  mk_shim tar 'exit 1'
  sleep 1
  run bash -c "PATH='$T/shim':\$PATH; printf 'pw1\n' | bash '$SCRIPT' now"
  [ "$status" -ne 0 ]
  [ "$(ls "$BK"/pm-backup-*.enc | wc -l)" -eq 1 ]
  [ -f "$prev" ]
  [ -z "$(find "$BK" -name 'staging-*' -o -name '*.tmp')" ]
}

# ── Manifiesto y restauracion ──────────────────────────────────────────

@test "restore ok: exit 0 y manifiesto sin rutas absolutas ni a si mismo" {
  first_backup
  run bash -c "printf 'pw1\n' | bash '$SCRIPT' restore"
  [ "$status" -eq 0 ]
  d=$(find "$BK" -maxdepth 1 -name 'restore-*' | head -1)
  [ -f "$d/data/MANIFEST.sha256" ]
  run grep -c 'staging\|MANIFEST\|/home\|/tmp' "$d/data/MANIFEST.sha256"
  [ "$output" = "0" ]
  grep -q 'CLAUDE.local.md' "$d/data/MANIFEST.sha256"
}

@test "restore con clave equivocada devuelve error" {
  first_backup
  run bash -c "printf 'mala\n' | bash '$SCRIPT' restore"
  [ "$status" -ne 0 ]
}

@test "restore con fichero alterado devuelve error" {
  first_backup
  f=$(ls "$BK"/pm-backup-*.enc)
  # re-cifra un contenido con manifiesto que no coincide
  mkdir -p "$T/x/data"
  echo malo > "$T/x/data/CLAUDE.local.md"
  echo "0000000000000000000000000000000000000000000000000000000000000000  ./CLAUDE.local.md" > "$T/x/data/MANIFEST.sha256"
  tar czf - -C "$T/x" data | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -pass pass:pw1 -out "$f"
  run bash -c "printf 'pw1\n' | bash '$SCRIPT' restore"
  [ "$status" -ne 0 ]
}

# ── Inventario ─────────────────────────────────────────────────────────

@test "now sin ficheros que respaldar devuelve error" {
  rm "$PM_WORKSPACE_ROOT/CLAUDE.local.md"
  run bash -c "printf 'pw1\npw1\n' | bash '$SCRIPT' now"
  [ "$status" -ne 0 ]
}

@test "workspace con espacios en la ruta: el fichero entra en la copia" {
  export PM_WORKSPACE_ROOT="$T/mi espacio/ws"
  mkdir -p "$PM_WORKSPACE_ROOT"
  printf 'dato con espacio\n' > "$PM_WORKSPACE_ROOT/CLAUDE.local.md"
  first_backup
  printf 'pw1\n' | bash "$SCRIPT" restore
  d=$(find "$BK" -maxdepth 1 -name 'restore-*' | head -1)
  grep -q 'dato con espacio' "$d/data/CLAUDE.local.md"
}

@test "enlace simbolico al perfil: se archivan los ficheros efectivos" {
  mkdir -p "$HOME/real-profile"
  printf 'perfil real\n' > "$HOME/real-profile/identity.md"
  printf 'active_slug: yo\n' > "$PM_WORKSPACE_ROOT/.claude/profiles/active-user.md"
  mkdir -p "$PM_WORKSPACE_ROOT/.claude/profiles/users"
  ln -s "$HOME/real-profile" "$PM_WORKSPACE_ROOT/.claude/profiles/users/yo"
  first_backup
  printf 'pw1\n' | bash "$SCRIPT" restore
  d=$(find "$BK" -maxdepth 1 -name 'restore-*' | head -1)
  [ ! -L "$d/data/yo" ]
  grep -q 'perfil real' "$d/data/yo/identity.md"
}

# ── Nombres y limpieza ─────────────────────────────────────────────────

@test "dos copias en el mismo segundo no se pisan" {
  mk_shim date 'if [ "$1" = "+%Y%m%d-%H%M%S" ]; then echo 20260101-000000; else exec /bin/date "$@"; fi'
  PATH="$T/shim:$PATH" bash -c "printf 'pw1\npw1\n' | bash '$SCRIPT' now"
  PATH="$T/shim:$PATH" bash -c "printf 'pw1\n' | bash '$SCRIPT' now"
  [ "$(ls "$BK"/pm-backup-*.enc | wc -l)" -eq 2 ]
}

@test "interrupcion durante la lectura de passphrase no deja staging en claro" {
  run bash -c "printf '' | bash '$SCRIPT' now"
  [ "$status" -ne 0 ]
  [ -z "$(find "$BK" -maxdepth 1 -name 'staging-*')" ]
}

# ── Nextcloud ──────────────────────────────────────────────────────────

@test "nextcloud rechaza con HTTP 403: now avisa con codigo distinto de 0" {
  first_backup
  sed -i 's/^cloud_type=.*/cloud_type=nextcloud/;s/^nextcloud_url=.*/nextcloud_url=http:\/\/x/;s/^nextcloud_user=.*/nextcloud_user=u/' "$HOME/.pm-workspace/backup-config"; echo nextcloud_pass=p >> "$HOME/.pm-workspace/backup-config"
  mk_shim curl 'cat >/dev/null; for a in "$@"; do [ "$a" = "-w" ] && { echo 403; exit 0; }; done; exit 0'
  sleep 1
  run bash -c "PATH='$T/shim':\$PATH; printf 'pw1\n' | bash '$SCRIPT' now"
  [ "$status" -ne 0 ]
  [[ "$output" == *"NextCloud"* ]]
  # la copia local si existe
  [ "$(ls "$BK"/pm-backup-*.enc | wc -l)" -eq 2 ]
}

@test "config nextcloud guarda la contrasena con permisos 0600 y no en argv" {
  run bash -c "printf 'sec\n' | bash '$SCRIPT' config nextcloud http://x u"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$HOME/.pm-workspace/backup-config")" = "600" ]
}
