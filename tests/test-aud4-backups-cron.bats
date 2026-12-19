#!/usr/bin/env bats
# Auditoría externa aud4 (backups/cron): éxito falso en backups.
# Cubre: vaults-backup-cron.sh (cúpula requerida ausente, verify NONE),
# backup.sh (HTTP 5xx en WebDAV, pipeline tar|openssl parcial),
# memory-backup-pm.sh (pipeline parcial, restore sin manifiesto).
# Ref: auditoría externa aud4 (backups/cron), hallazgos P1-1..P1-4 y P2-1.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  ROOT="$(pwd)"
  T="$(mktemp -d "${TMPDIR:-/tmp}/aud4.XXXXXX")"
  export HOME="$T/home"; mkdir -p "$HOME/.savia-vaults" "$HOME/.pm-workspace/backups"
  export SAVIA_VAULTS_DIR="$T/vaults"; mkdir -p "$SAVIA_VAULTS_DIR"
  export SAVIA_VAULTS_BACKUP_DIR="$T/backups"
  mkdir -p "$T/bin"
}
teardown() { [[ -n "${T:-}" ]] && find "$T" -delete 2>/dev/null; cd /; return 0; }

# Carga backup.sh como librería (sin ejecutar main)
load_backup_lib() {
  sed 's/^main "\$@"$//' "$ROOT/scripts/backup.sh" > "$T/b.sh"
  sed -i "s|^SCRIPTS_DIR=.*|SCRIPTS_DIR=\"$ROOT/scripts\"|" "$T/b.sh"
}

# ── P1-1 vaults-backup-cron ─────────────────────────────────────────
@test "vaults run: sin ninguna cúpula devuelve error" {
  run bash scripts/vaults-backup-cron.sh run
  [ "$status" -ne 0 ]
}

@test "vaults run: cúpula requerida ausente falla aunque otras existan" {
  mkdir -p "$SAVIA_VAULTS_DIR/SaviaLabs" && echo x > "$SAVIA_VAULTS_DIR/SaviaLabs/a.md"
  run bash scripts/vaults-backup-cron.sh run
  [ "$status" -ne 0 ]
}

@test "vaults run: cúpula ausente declarada opcional no falla" {
  for d in SaviaLabs SaviaLearning; do mkdir -p "$SAVIA_VAULTS_DIR/$d"; echo x > "$SAVIA_VAULTS_DIR/$d/a.md"; done
  SAVIA_BACKUP_OPTIONAL_DOMES="savia-docs" run bash scripts/vaults-backup-cron.sh run
  [ "$status" -eq 0 ]
}

@test "vaults --verify: NONE cuenta como fallo" {
  run bash scripts/vaults-backup-cron.sh --verify
  [ "$status" -ne 0 ]
  [[ "$output" == *"NONE"* ]]
}

# ── P1-2 backup.sh WebDAV HTTP ──────────────────────────────────────
# curl falso: MKCOL ok; PUT devuelve HTTP $1 (exit 0 salvo con --fail y >=400)
fake_curl() {
  cat > "$T/bin/curl" <<EOS
#!/bin/bash
code=$1
[[ "\$*" == *MKCOL* ]] && exit 0
fail=0; wcode=0
for a in "\$@"; do
  case "\$a" in --fail|-f|--fail-with-body|-sf|-fs) fail=1;; esac
  [[ "\$a" == *http_code* ]] && wcode=1
done
[[ \$wcode -eq 1 ]] && printf '%s' "\$code"
if [[ \$fail -eq 1 && \$code -ge 400 ]]; then exit 22; fi
exit 0
EOS
  chmod +x "$T/bin/curl"
}

run_upload() {
  printf 'cloud_type=nextcloud\nnextcloud_url=http://x.invalid\nnextcloud_user=u\nnextcloud_pass=p\n' > "$HOME/.pm-workspace/backup-config"
  echo data > "$T/f.enc"
  load_backup_lib
  PATH="$T/bin:$PATH" run bash -c "source '$T/b.sh'; upload_nextcloud '$T/f.enc'"
}

@test "backup.sh upload: HTTP 500 no se anuncia como subido y falla" {
  fake_curl 500
  run_upload
  [ "$status" -ne 0 ]
  [[ "$output" != *"Subido a NextCloud"* ]]
}

@test "backup.sh upload: HTTP 201 se anuncia como subido" {
  fake_curl 201
  run_upload
  [ "$status" -eq 0 ]
  [[ "$output" == *"Subido a NextCloud"* ]]
}

# curl falso que vuelca la config recibida por stdin (-K -)
fake_curl_capture() {
  cat > "$T/bin/curl" <<'EOS'
#!/bin/bash
[[ "$*" == *MKCOL* ]] && { cat >/dev/null; exit 0; }
cat > "$CAPTURE_DIR/put.cfg"
for a in "$@"; do [[ "$a" == *http_code* ]] && printf '201'; done
exit 0
EOS
  chmod +x "$T/bin/curl"
}

@test "backup.sh upload: contrasena con comilla y barra invertida llega intacta a curl" {
  fake_curl_capture
  export CAPTURE_DIR="$T"
  local pass='pa"ss\w\\x"'
  printf 'cloud_type=nextcloud\nnextcloud_url=http://x.invalid\nnextcloud_user=u\nnextcloud_pass=%s\n' "$pass" > "$HOME/.pm-workspace/backup-config"
  echo data > "$T/f.enc"
  load_backup_lib
  PATH="$T/bin:$PATH" run bash -c "source '$T/b.sh'; upload_nextcloud '$T/f.enc'"
  [ "$status" -eq 0 ]
  # Decodifica la config como lo hace curl: valor entre comillas, \\ y \" escapados
  run python3 -I -c '
import re, sys
line = open(sys.argv[1]).read().rstrip("\n")
m = re.fullmatch(r"user = \"((?:[^\"\\]|\\.)*)\"", line)
assert m, "config de curl mal formada: " + line
print(re.sub(r"\\(.)", r"\1", m.group(1)), end="")
' "$T/put.cfg"
  [ "$status" -eq 0 ]
  [ "$output" = "u:$pass" ]
}

# ── P1-3 backup.sh do_encrypt con tar parcial ───────────────────────
fake_tar_fail() {
  cat > "$T/bin/tar" <<'EOS'
#!/bin/bash
printf 'PARTIAL-STREAM'
exit 2
EOS
  chmod +x "$T/bin/tar"
}

@test "backup.sh do_encrypt: tar falla -> error y sin .enc residual" {
  fake_tar_fail
  mkdir -p "$T/src"; echo a > "$T/src/a"
  load_backup_lib
  PATH="$T/bin:$PATH" run bash -c "source '$T/b.sh'; do_encrypt '$T/src' '$T/out.enc' pw"
  [ "$status" -ne 0 ]
  [ ! -f "$T/out.enc" ]
}

@test "backup.sh do_encrypt: camino feliz cifra y devuelve 0" {
  mkdir -p "$T/src"; echo a > "$T/src/a"
  load_backup_lib
  run bash -c "source '$T/b.sh'; do_encrypt '$T/src' '$T/out.enc' pw"
  [ "$status" -eq 0 ]
  [ -s "$T/out.enc" ]
}

# ── P1-4 memory-backup-pm.sh pipeline parcial ───────────────────────
mem_env() {
  export SAVIA_BACKUP_PM_REPO="$T/pm"; mkdir -p "$T/pm"
  export SAVIA_BACKUP_PASSPHRASE=pw
}

@test "memory-backup backup: tar falla -> error, sin .enc y sin éxito anunciado" {
  mem_env; fake_tar_fail
  PATH="$T/bin:$PATH" run bash scripts/memory-backup-pm.sh backup
  [ "$status" -ne 0 ]
  [[ "$output" != *"Backup cifrado:"* ]]
  [ -z "$(ls "$T/pm/memory-backup/"*.enc 2>/dev/null)" ]
}

@test "memory-backup backup: fallo no rota backups previos" {
  mem_env; mkdir -p "$T/pm/memory-backup"
  for i in 1 2 3; do echo old > "$T/pm/memory-backup/memory-backup-2020010$i-000000.enc"; done
  fake_tar_fail
  PATH="$T/bin:$PATH" run bash scripts/memory-backup-pm.sh backup
  [ "$status" -ne 0 ]
  [ "$(ls "$T/pm/memory-backup/"*.enc | wc -l)" -eq 3 ]
}

# ── P2-1 restore sin manifiesto ─────────────────────────────────────
make_payload_backup() { # $1 = 1 → manifiesto vacío; 0 → sin manifiesto
  mkdir -p "$T/pm/memory-backup" "$T/payload"
  echo '{}' > "$T/payload/META.json"
  [[ "$1" == 1 ]] && : > "$T/payload/MANIFEST.sha256"
  tar czf - -C "$T/payload" . | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -pass pass:pw \
    -out "$T/pm/memory-backup/memory-backup-20200101-000000.enc"
}

@test "memory-backup restore: archivo sin MANIFEST.sha256 no es 'Integridad OK'" {
  mem_env; make_payload_backup 0
  run bash scripts/memory-backup-pm.sh restore <<< "n"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Integridad OK"* ]]
}

@test "memory-backup restore: manifiesto vacío no es 'Integridad OK'" {
  mem_env; make_payload_backup 1
  run bash scripts/memory-backup-pm.sh restore <<< "n"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Integridad OK"* ]]
}

# ── P2-b: archivos antiguos cuyo manifiesto se lista a sí mismo ─────
@test "memory-backup restore: archivo antiguo con MANIFEST.sha256 autolistado verifica" {
  mem_env; mkdir -p "$T/pm/memory-backup" "$T/payload"
  echo '{"ts":"x","machine":"m","auto_memory_count":0,"jsonl_entries":0}' > "$T/payload/META.json"
  { echo "$(sha256sum "$T/payload/META.json" | cut -d' ' -f1)  META.json"
    echo "0000000000000000000000000000000000000000000000000000000000000000  MANIFEST.sha256"
  } > "$T/payload/MANIFEST.sha256"
  tar czf - -C "$T/payload" . | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -pass pass:pw \
    -out "$T/pm/memory-backup/memory-backup-20200101-000000.enc"
  run bash scripts/memory-backup-pm.sh restore <<< "n"
  [[ "$output" == *"Integridad OK"* ]]
  [[ "$output" != *"CORRUPTO"* ]]
}

# ── Adyacente: el manifiesto no puede listarse a sí mismo ───────────
@test "memory-backup: backup y restore reales verifican la integridad (ida y vuelta)" {
  mem_env
  run bash scripts/memory-backup-pm.sh backup
  [ "$status" -eq 0 ]
  run bash scripts/memory-backup-pm.sh restore <<< "n"
  [[ "$output" == *"Integridad OK"* ]]
  [[ "$output" != *"CORRUPTO"* ]]
}
