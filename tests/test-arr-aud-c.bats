#!/usr/bin/env bats
# Auditorías Codex 2026-12-23: hashline-edit, tabular, backup, watchdog y daemons.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR"
  EDIT="$ROOT/scripts/hashline-edit.sh"
  GUARD="$ROOT/scripts/hashline-guard.sh"
  export HASHLINE_LOG="$T/hashline.log"
  mkdir -p "$T/bin"
}

# python3 interpuesto: cambia el fichero entre la comprobación y la escritura.
external_write() { # fichero contenido_printf
  local real
  real="$(command -v python3)"
  printf '%s' "$2" > "$T/new-content"
  cat > "$T/bin/python3" <<WRAP
#!/usr/bin/env bash
if [ "\$#" -ge 6 ] || { [ "\$#" -eq 4 ] && [ "\$1" = "-" ]; }; then cp "$T/new-content" "$1"; fi
exec "$real" "\$@"
WRAP
  chmod +x "$T/bin/python3"
}

# ── hashline ────────────────────────────────────────────────────────────────

@test "hashline: contexto cambiado entre guard y escritura no se edita" {
  printf 'before\nTARGET\nafter\n' > "$T/f"
  h=$(bash "$GUARD" anchor "$T/f" 2 | head -1)
  external_write "$T/f" $'changed\nTARGET\nafter\n'
  PATH="$T/bin:$PATH" run bash "$EDIT" "$T/f" TARGET NEW "$h"
  [ "$status" -eq 1 ]
  [ "$(cat "$T/f")" = $'changed\nTARGET\nafter' ]
}

@test "hashline: aparece otra coincidencia anterior y no se edita la equivocada" {
  printf 'a\nb\nTARGET\n' > "$T/f"
  external_write "$T/f" $'TARGET\nb\nTARGET\n'
  PATH="$T/bin:$PATH" run bash "$EDIT" "$T/f" TARGET NEW
  [ "$status" -eq 1 ]
  [ "$(cat "$T/f")" = $'TARGET\nb\nTARGET' ]
}

@test "hashline: bloque multilínea cuya primera línea se repite antes usa su ancla" {
  printf 'foo\nx\ny\nfoo\nbar\nz\n' > "$T/f"
  h=$(bash "$GUARD" anchor "$T/f" 4 | head -1)
  run bash "$EDIT" "$T/f" $'foo\nbar' NEW "$h"
  [ "$status" -eq 0 ]
  [ "$(cat "$T/f")" = $'foo\nx\ny\nNEW\nz' ]
}

@test "hashline: ancla válida al final de un fichero sin salto final" {
  printf 'a\nb\nTARGET' > "$T/f"
  h=$(bash "$GUARD" anchor "$T/f" 3 | head -1)
  run bash "$EDIT" "$T/f" TARGET NEW "$h"
  [ "$status" -eq 0 ]
  [ "$(cat "$T/f")" = $'a\nb\nNEW' ]
}

@test "hashline: un enlace simbólico se rechaza y el destino no cambia" {
  printf 'TARGET\n' > "$T/real"
  ln -s "$T/real" "$T/link"
  run bash "$EDIT" "$T/link" TARGET NEW
  [ "$status" -ne 0 ]
  [ "$(cat "$T/real")" = "TARGET" ]
}

# El registro no bloquea (SE-402), pero un fallo al escribirlo no queda oculto:
# verify trata la falta de registro como cambio sin atribuir.
@test "edit-ledger: si no se puede escribir el registro, verify --strict lo marca" {
  git init -q "$T/repo"
  git -C "$T/repo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
  printf 'x\n' > "$T/repo/f.txt"
  : > "$T/no-es-directorio"
  export SAVIA_EDIT_LEDGER_DIR="$T/no-es-directorio/edits"
  printf '{"session_id":"s","tool_name":"Write","tool_input":{"file_path":"%s"}}' "$T/repo/f.txt" \
    | bash "$ROOT/scripts/edit-ledger.sh" record
  cd "$T/repo"
  run bash "$ROOT/scripts/edit-ledger.sh" verify --base HEAD --strict
  [ "$status" -eq 1 ]
  [[ "$output" == *f.txt* ]]
}

# ── tabular ─────────────────────────────────────────────────────────────────

@test "tabular: si el perfilado falla, un solo error, sin fallback crudo y rc distinto de 0" {
  cp "$ROOT/scripts/tabular-summarize.sh" "$T/"
  printf 'import sys\nprint("{\\"error\\":\\"x\\"}")\nsys.exit(1)\n' > "$T/tabular-profile.py"
  printf 'a,b\n1,2\n3,4\n5,6\n7,8\n9,10\n11,12\n' > "$T/d.csv"
  run bash "$T/tabular-summarize.sh" "$T/d.csv"
  [ "$status" -ne 0 ]
  [ "$output" = '{"error":"profiling failed"}' ]
}

@test "tabular: mcp-tool sigue devolviendo JSON válido cuando el perfilado falla" {
  command -v jq >/dev/null || skip "jq no disponible"
  cp "$ROOT/scripts/tabular-summarize.sh" "$ROOT/scripts/tabular-mcp-tool.sh" "$T/"
  printf 'import sys\nsys.exit(1)\n' > "$T/tabular-profile.py"
  printf 'a,b\n1,2\n3,4\n5,6\n7,8\n9,10\n11,12\n' > "$T/d.csv"
  run bash "$T/tabular-mcp-tool.sh" --source "$T/d.csv" --question q
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.profile.error == "profiling failed"'
}

@test "tabular: --sample no lee el CSV más allá de la muestra" {
  { echo 'a,b'; seq 1 20000 | sed 's/.*/&,&/'; printf '\377,1\n'; } > "$T/d.csv"
  run python3 "$ROOT/scripts/tabular-profile.py" --sample 1 "$T/d.csv"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"rows": 1'* ]]
}

@test "tabular: JSON por encima del límite de bytes se rechaza sin cargarlo" {
  printf '[' > "$T/big.json"
  truncate -s 101M "$T/big.json"
  run python3 "$ROOT/scripts/tabular-profile.py" "$T/big.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"too large"* ]]
}

# ── backup ──────────────────────────────────────────────────────────────────

@test "backup: now sin ficheros que respaldar falla" {
  mkdir -p "$T/home" "$T/ws"
  HOME="$T/home" PM_WORKSPACE_ROOT="$T/ws" run bash "$ROOT/scripts/backup.sh" now
  [ "$status" -ne 0 ]
  [[ "$output" == *"No hay ficheros"* ]]
}

# Copia cifrada sintética. $1: integra | alterada | sin-manifiesto | formato-anterior
restore_backup() {
  local d="$T/pl/data" pw="clave-inventada-123" bk="$T/home/.pm-workspace/backups"
  mkdir -p "$d" "$bk" "$T/ws"
  echo uno > "$d/uno.txt"
  (cd "$d" && sha256sum ./uno.txt) > "$T/manifest"
  case "$1" in
    integra)  cp "$T/manifest" "$d/MANIFEST.sha256" ;;
    alterada) cp "$T/manifest" "$d/MANIFEST.sha256"; echo otro > "$d/uno.txt" ;;
    formato-anterior)
      sed 's#  \./#  /home/otra/.pm-workspace/backups/staging-42/data/#' \
        "$T/manifest" > "$d/MANIFEST.sha256" ;;
  esac
  tar czf - -C "$T/pl" data | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 \
    -pass "pass:$pw" -out "$bk/pm-backup-20260101-000000.enc"
  HOME="$T/home" PM_WORKSPACE_ROOT="$T/ws" run bash "$ROOT/scripts/backup.sh" restore <<< "$pw"
}

@test "backup: restore con un fichero alterado falla, lo nombra y no anuncia éxito" {
  restore_backup alterada
  [ "$status" -ne 0 ]
  [[ "$output" == *uno.txt* ]]
  [[ "$output" != *"Ficheros restaurados"* ]]
}

@test "backup: restore sin MANIFEST.sha256 falla" {
  restore_backup sin-manifiesto
  [ "$status" -ne 0 ]
  [[ "$output" != *"Ficheros restaurados"* ]]
}

@test "backup: restore de una copia íntegra, también con el manifiesto anterior" {
  restore_backup integra
  [ "$status" -eq 0 ]
  [[ "$output" == *"Integridad verificada"* ]]
  restore_backup formato-anterior
  [ "$status" -eq 0 ]
  [[ "$output" == *"Integridad verificada"* ]]
}

# ── watchdog ────────────────────────────────────────────────────────────────

# Una vuelta del bucle con red caída. La ruta compartida antigua se redirige a
# un directorio de prueba: el test nunca toca la real.
watchdog_once() {
  mkdir -p "$T/home" "$T/shared"
  printf 'emergency\n' > "$T/shared/state"
  sed "s#/tmp/savia-watchdog#$T/shared#g" "$ROOT/scripts/savia-watchdog.sh" > "$T/wd.sh"
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/curl"
  printf '#!/bin/sh\nexit 0\n' > "$T/bin/wall"
  cp "$T/bin/wall" "$T/bin/ollama"
  cp "$T/bin/wall" "$T/bin/systemctl"
  printf '#!/bin/sh\n[ "$1" = 3 ] && exit 0\nkill "$PPID"\n' > "$T/bin/sleep"
  chmod +x "$T/bin/"*
  HOME="$T/home" PATH="$T/bin:$PATH" SAVIA_WATCHDOG_THRESHOLD=1 \
    timeout 20 bash "$T/wd.sh"
}

@test "watchdog: un estado precreado en ruta compartida no anula la emergencia" {
  run watchdog_once
  [ "$(cat "$T/home/.savia/watchdog/state")" = "emergency" ]
  grep -q "EMERGENCY ACTIVATED" "$T/home/.savia/watchdog/watchdog.log"
  [ "$(stat -c %a "$T/home/.savia/watchdog")" = "700" ]
}

@test "watchdog: un directorio de estado que es enlace simbólico se rechaza" {
  mkdir -p "$T/home/.savia" "$T/ajeno"
  ln -s "$T/ajeno" "$T/home/.savia/watchdog"
  run watchdog_once
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$T/ajeno")" ]
}

# ── check-daemon-auth ───────────────────────────────────────────────────────

status_files() { # contenido account1 (account2 siempre sano)
  export SAVIA_DAEMON_STATUS_DIR="$T"
  NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  printf '%s' "${1//@NOW@/$NOW}" > "$T/account1-status.json"
  printf '{"status":"running","ts":"%s","pid":%s}' "$NOW" "$$" > "$T/account2-status.json"
}

@test "daemon-auth: running reciente con proceso muerto no es ok" {
  sleep 0 & dead=$!
  wait "$dead"
  status_files "{\"status\":\"running\",\"ts\":\"@NOW@\",\"pid\":$dead}"
  run bash "$ROOT/scripts/check-daemon-auth.sh"
  [ "$status" -eq 3 ]
}

@test "daemon-auth: running con proceso vivo es ok" {
  status_files "{\"status\":\"running\",\"ts\":\"@NOW@\",\"pid\":$$}"
  run bash "$ROOT/scripts/check-daemon-auth.sh"
  [ "$status" -eq 0 ]
}

@test "daemon-auth: running reciente sin pid no es ok" {
  status_files '{"status":"running","ts":"@NOW@"}'
  run bash "$ROOT/scripts/check-daemon-auth.sh"
  [ "$status" -eq 3 ]
}

@test "daemon-auth: texto que no es JSON es corrupto" {
  status_files 'basura "status":"running" "ts":"@NOW@"'
  run bash "$ROOT/scripts/check-daemon-auth.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *CORRUPT* ]]
}

@test "daemon-auth: un status con caracteres ajenos es corrupto" {
  status_files '{"status":"run\"ning","ts":"@NOW@"}'
  run bash "$ROOT/scripts/check-daemon-auth.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *CORRUPT* ]]
}

@test "daemon-auth: el daemon anota su pid en el estado running" {
  grep -q '"pid": os.getpid()' "$ROOT/scripts/browser-daemon.py"
}
