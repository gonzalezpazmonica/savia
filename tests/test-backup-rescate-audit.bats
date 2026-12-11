#!/usr/bin/env bats
# test-backup-rescate-audit.bats — arreglos de la auditoría externa de backup/rescate
# (memvid-backup.py, backup.sh, vault-ops.sh). Todo en un directorio temporal.

set -uo pipefail
ROOT="$BATS_TEST_DIRNAME/.."
MEMVID="$ROOT/scripts/memvid-backup.py"

setup() {
  T="$(mktemp -d)"
  export T
  mkdir -p "$T/src"
  echo "N3-marker-plaintext" > "$T/src/secret.md"
  mkdir -p "$T/bin"
}

teardown() {
  [[ -n "${T:-}" && -d "$T" ]] && rm -rf "$T" || true
}

# ── memvid-backup: cifrado por defecto ───────────────────────────────

@test "memvid pack: sin passphrase ni --allow-plaintext se niega y no crea archivo" {
  run python3 "$MEMVID" pack --src "$T/src" --out "$T/b.bin" --json
  [ "$status" -ne 0 ]
  [ ! -e "$T/b.bin" ]
}

@test "memvid pack: con MEMVID_PASSPHRASE el archivo va cifrado (sin tar legible)" {
  MEMVID_PASSPHRASE=pw run python3 "$MEMVID" pack --src "$T/src" --out "$T/b.bin" --json
  [ "$status" -eq 0 ]
  run tar tzf "$T/b.bin"
  [ "$status" -ne 0 ]
  run grep -c "N3-marker-plaintext" "$T/b.bin"
  [ "$output" = "0" ]
}

@test "memvid: ida y vuelta cifrada con la passphrase correcta; con otra falla" {
  MEMVID_PASSPHRASE=pw python3 "$MEMVID" pack --src "$T/src" --out "$T/b.bin" --json >/dev/null
  MEMVID_PASSPHRASE=pw run python3 "$MEMVID" restore --src "$T/b.bin" --out "$T/r" --json
  [ "$status" -eq 0 ]
  run cat "$T/r/src/secret.md"
  [[ "$output" == *"N3-marker-plaintext"* ]]
  MEMVID_PASSPHRASE=mala run python3 "$MEMVID" restore --src "$T/b.bin" --out "$T/r2" --json
  [ "$status" -ne 0 ]
}

@test "memvid pack: --allow-plaintext sigue permitiendo copia sin cifrar" {
  run python3 "$MEMVID" pack --src "$T/src" --out "$T/b.tgz" --allow-plaintext --json
  [ "$status" -eq 0 ]
  run tar tzf "$T/b.tgz"
  [ "$status" -eq 0 ]
}

# ── memvid-backup: restore seguro ────────────────────────────────────

@test "memvid restore: no sobrescribe ficheros existentes sin --overwrite" {
  python3 "$MEMVID" pack --src "$T/src" --out "$T/b.tgz" --allow-plaintext --json >/dev/null
  mkdir -p "$T/r/src"
  echo "LOCAL-ORIGINAL" > "$T/r/src/secret.md"
  run python3 "$MEMVID" restore --src "$T/b.tgz" --out "$T/r" --json
  [ "$status" -ne 0 ]
  run cat "$T/r/src/secret.md"
  [ "$output" = "LOCAL-ORIGINAL" ]
}

@test "memvid restore: rechaza miembros con ../ y no escribe fuera del destino" {
  python3 - "$T" <<'PY'
import sys, tarfile, io
t = sys.argv[1]
with tarfile.open(f"{t}/evil.tgz", "w:gz") as tar:
    data = b"pwned"
    ti = tarfile.TarInfo("../escapado.txt")
    ti.size = len(data)
    tar.addfile(ti, io.BytesIO(data))
PY
  run python3 "$MEMVID" restore --src "$T/evil.tgz" --out "$T/r" --json
  [ "$status" -ne 0 ]
  [ ! -e "$T/escapado.txt" ]
}

@test "memvid restore: rechaza enlaces simbólicos que apuntan fuera" {
  python3 - "$T" <<'PY'
import sys, tarfile
t = sys.argv[1]
with tarfile.open(f"{t}/evil2.tgz", "w:gz") as tar:
    ti = tarfile.TarInfo("enlace")
    ti.type = tarfile.SYMTYPE
    ti.linkname = "/etc"
    tar.addfile(ti)
PY
  run python3 "$MEMVID" restore --src "$T/evil2.tgz" --out "$T/r" --json
  [ "$status" -ne 0 ]
  [ ! -L "$T/r/enlace" ]
}

# ── memvid-backup: verify ────────────────────────────────────────────

@test "memvid verify: tar.gz sin miembros se rechaza" {
  python3 - "$T" <<'PY'
import sys, tarfile
with tarfile.open(f"{sys.argv[1]}/vacio.tgz", "w:gz"):
    pass
PY
  run python3 "$MEMVID" verify --src "$T/vacio.tgz" --json
  [ "$status" -ne 0 ]
}

# ── backup.sh ────────────────────────────────────────────────────────

backup_env() {
  export HOME="$T/home"
  mkdir -p "$HOME" "$T/ws"
  export PM_WORKSPACE_ROOT="$T/ws"
}

@test "backup now: sin ficheros que respaldar sale con error" {
  backup_env
  run bash -c "printf 'pw\npw\n' | bash '$ROOT/scripts/backup.sh' now"
  [ "$status" -ne 0 ]
}

@test "backup now: si falla openssl sale con error y no dice completado" {
  backup_env
  echo "x" > "$T/ws/CLAUDE.local.md"
  printf '#!/bin/sh\ncat >/dev/null\nexit 1\n' > "$T/bin/openssl"
  chmod +x "$T/bin/openssl"
  run bash -c "printf 'pw\npw\n' | PATH='$T/bin':\$PATH bash '$ROOT/scripts/backup.sh' now"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Backup completado"* ]]
}

nextcloud_setup() {
  backup_env
  echo "x" > "$T/ws/CLAUDE.local.md"
  mkdir -p "$HOME/.pm-workspace"
  printf 'auto_backup=false\nlast_backup=0\ncloud_type=nextcloud\nnextcloud_url=http://nc.invalid\nnextcloud_user=u\nnextcloud_pass=p\n' > "$HOME/.pm-workspace/backup-config"
}

@test "backup now: un HTTP 500 en la subida a Nextcloud no cuenta como subido" {
  nextcloud_setup
  # curl simulado: responde 500 con código de salida 0 (como curl sin --fail)
  printf '#!/bin/sh\nprintf "500"\nexit 0\n' > "$T/bin/curl"
  chmod +x "$T/bin/curl"
  run bash -c "printf 'pw\npw\n' | PATH='$T/bin':\$PATH bash '$ROOT/scripts/backup.sh' now"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Subido a NextCloud"* ]]
}

@test "backup now: un HTTP 201 en la subida a Nextcloud sí cuenta como subido" {
  nextcloud_setup
  printf '#!/bin/sh\nprintf "201"\nexit 0\n' > "$T/bin/curl"
  chmod +x "$T/bin/curl"
  run bash -c "printf 'pw\npw\n' | PATH='$T/bin':\$PATH bash '$ROOT/scripts/backup.sh' now"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Subido a NextCloud"* ]]
}

# ── vault-ops.sh ─────────────────────────────────────────────────────

vault_ws() {
  export HOME="$T/home"
  export VAULT_PATH="$T/vault"
  WS="$T/wsv"
  mkdir -p "$HOME" "$WS/scripts" "$WS/.claude/profiles/users/alice" "$WS/.claude/instincts"
  cp "$ROOT/scripts/vault.sh" "$ROOT/scripts/vault-ops.sh" "$WS/scripts/"
  printf 'active_slug: alice\n' > "$WS/.claude/profiles/active-user.md"
  echo "PERFIL-LOCAL" > "$WS/.claude/profiles/users/alice/nota.md"
  echo "INSTINTO-LOCAL" > "$WS/.claude/instincts/registro.json"
  # remoto de pruebas
  mkdir -p "$T/remote-src/profile" "$T/remote-src/instincts"
  echo r > "$T/remote-src/profile/a.md"; echo r > "$T/remote-src/instincts/b.json"
  git -C "$T/remote-src" init -q -b main
  git -C "$T/remote-src" add -A
  git -C "$T/remote-src" -c user.email=t@t -c user.name=t commit -qm init
}

@test "vault restore: no borra los datos locales de perfil e instincts" {
  vault_ws
  run bash "$WS/scripts/vault.sh" restore "$T/remote-src"
  [ "$status" -eq 0 ]
  run grep -rl "PERFIL-LOCAL" "$WS/.claude/profiles"
  [[ "$output" == *"nota.md"* ]]
  run grep -rl "INSTINTO-LOCAL" "$WS/.claude"
  [[ "$output" == *"registro.json"* ]]
}

# ── vault-export ─────────────────────────────────────────────────────

@test "vault export: si falla openssl no anuncia éxito y sale con error" {
  export HOME="$T/home"; mkdir -p "$HOME"
  export VAULT_PATH="$T/vault"
  mkdir -p "$VAULT_PATH/.git" "$T/wsx/scripts"
  cp "$ROOT/scripts/vault.sh" "$ROOT/scripts/vault-ops.sh" "$T/wsx/scripts/"
  printf '#!/bin/sh\ncat >/dev/null\nexit 1\n' > "$T/bin/openssl"
  chmod +x "$T/bin/openssl"
  run bash -c "echo pw | PATH='$T/bin':\$PATH bash '$T/wsx/scripts/vault.sh' export '$T/out.enc'"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Exported"* ]]
  [ ! -e "$T/out.enc" ]
}
