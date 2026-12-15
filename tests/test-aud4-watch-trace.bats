#!/usr/bin/env bats
# Auditoría externa aud4 (watch/trace): symlinks, redacción, fallos visibles.
# Todo en directorio temporal; no toca ~/.savia ni el repo real.

bats_require_minimum_version 1.5.0
setup() {
  cd "$BATS_TEST_DIRNAME/.."
  T="$BATS_TEST_TMPDIR"
  export PROJECT_ROOT="$T/proj"
  export SAVIA_INSTALL_LOG="$T/home/install.log"
  mkdir -p "$PROJECT_ROOT/output/install-logs" "$T/home" "$T/outside"
  SECRET="ghp_$(printf 'a%.0s' $(seq 1 36))"
}

@test "bootstrap-log: no escribe a través de un symlink del log diario" {
  : > "$T/outside/target"
  ln -s "$T/outside/target" "$PROJECT_ROOT/output/install-logs/$(date -u +%Y%m%d)-install.tsv"
  run bash scripts/savia-bootstrap-log.sh write paso 0 marker
  [ ! -s "$T/outside/target" ]
  [[ "$output" != logged:* ]]
  [[ "$output" == *degradado* ]]
}

@test "bootstrap-log: no escribe a través de un symlink del log rotativo" {
  : > "$T/outside/target"
  ln -s "$T/outside/target" "$SAVIA_INSTALL_LOG"
  run bash scripts/savia-bootstrap-log.sh write paso 0 marker
  [ ! -s "$T/outside/target" ]
  [[ "$output" == *degradado* ]]
}

@test "bootstrap-log: rechaza LOG_DIR symlink" {
  rm -rf "$PROJECT_ROOT/output/install-logs"
  ln -s "$T/outside" "$PROJECT_ROOT/output/install-logs"
  run bash scripts/savia-bootstrap-log.sh write paso 0 marker
  [ -z "$(ls -A "$T/outside")" ]
  [[ "$output" == *degradado* ]]
}

@test "bootstrap-log: redacta secretos de MSG en ambos registros" {
  run bash scripts/savia-bootstrap-log.sh write paso 0 "token=$SECRET"
  [ "$status" -eq 0 ]
  ! grep -rq "$SECRET" "$PROJECT_ROOT/output/install-logs" "$SAVIA_INSTALL_LOG"
  grep -q "REDACTED" "$SAVIA_INSTALL_LOG"
}

@test "bootstrap-log: fallo de escritura no afirma logged" {
  mkdir -p "$SAVIA_INSTALL_LOG"   # destino no escribible (es un directorio)
  run bash scripts/savia-bootstrap-log.sh write paso 0 marker
  [ "$status" -eq 0 ]
  [[ "$output" != logged:* ]]
  [[ "$output" == *degradado* ]]
}

@test "bootstrap-log: camino sano sigue diciendo logged" {
  run bash scripts/savia-bootstrap-log.sh write paso 0 ok
  [ "$status" -eq 0 ]
  [[ "$output" == logged:* ]]
}

@test "otel-emit/trace: valores con secretos se redactan en el JSONL" {
  export SAVIA_TELEMETRY_FILE="$T/tel.jsonl"
  run bash scripts/savia-trace.sh start audit.event "note=$SECRET" "auth=Bearer abcdef0123456789abcdef"
  [ "$status" -eq 0 ]
  ! grep -q "$SECRET" "$T/tel.jsonl"
  ! grep -q "abcdef0123456789abcdef" "$T/tel.jsonl"
  grep -q "REDACTED" "$T/tel.jsonl"
}

@test "trace: emisor que falla se señala degradado, sin romper el flujo" {
  W="$T/ws"; mkdir -p "$W/scripts"
  printf '#!/bin/sh\nexit 9\n' > "$W/scripts/otel-emit.sh"; chmod +x "$W/scripts/otel-emit.sh"
  CLAUDE_PROJECT_DIR="$W" run --separate-stderr bash scripts/savia-trace.sh start e.x
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^00-[0-9a-f]{32}-[0-9a-f]{16}-01$ ]]
  [[ "$stderr" == *degradad* ]]
}

@test "trace: emisor ausente se señala degradado" {
  W="$T/ws2"; mkdir -p "$W/scripts"
  CLAUDE_PROJECT_DIR="$W" run --separate-stderr bash scripts/savia-trace.sh end e.x
  [ "$status" -eq 0 ]
  [[ "$stderr" == *degradad* ]]
}

@test "status: sin python con cola válida es degradado y sale != 0" {
  H="$T/h"; mkdir -p "$H/.savia" "$T/bin"
  echo '{"current_task":{"title":"x"}}' > "$H/.savia/work-queue.json"
  for b in tail sed; do ln -s "$(command -v $b)" "$T/bin/$b"; done
  HOME="$H" PATH="$T/bin" run "$(command -v bash)" scripts/savia-status.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *degradado* ]]
}

@test "status: camino sano sigue en 0" {
  H="$T/h2"; mkdir -p "$H/.savia"
  echo '{"current_task":{"title":"x"}}' > "$H/.savia/work-queue.json"
  HOME="$H" run bash scripts/savia-status.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"Tarea: x"* ]]
}

@test "watch: rechaza un live.log symlink" {
  H="$T/h3"; mkdir -p "$H/.savia"; : > "$T/outside/t"
  ln -s "$T/outside/t" "$H/.savia/live.log"
  HOME="$H" run timeout 3 bash scripts/savia-watch.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *symlink* ]]
}

# ── Ronda 2 (revisión r1) ────────────────────────────────────────────────────

@test "otel-emit: redacta el valor cuando la CLAVE indica credencial" {
  export SAVIA_TELEMETRY_FILE="$T/tel2.jsonl"
  K1="pass""word"; K2="api""_key"; K3="Author""ization"; K4="my_tok""en"
  run bash scripts/otel-emit.sh ev "$K1=marcadorA" "$K2=marcadorB" "$K3=marcadorC" "$K4=marcadorD" "nombre=visible"
  [ "$status" -eq 0 ]
  ! grep -q "marcador" "$T/tel2.jsonl"
  grep -q "REDACTED" "$T/tel2.jsonl"
  grep -q '"nombre":"visible"' "$T/tel2.jsonl"
}

@test "bootstrap-log: rechaza el directorio del log rotativo si es symlink" {
  mkdir -p "$T/ext"
  ln -s "$T/ext" "$T/linkdir"
  export SAVIA_INSTALL_LOG="$T/linkdir/install.log"
  run bash scripts/savia-bootstrap-log.sh write paso 0 marker
  [ ! -e "$T/ext/install.log" ]
  [[ "$output" == *degradado* ]]
}

@test "bootstrap-log: fichero rotativo de solo lectura no afirma logged" {
  [ "$(id -u)" -ne 0 ] || skip "root ignora permisos"
  : > "$SAVIA_INSTALL_LOG"; chmod 444 "$SAVIA_INSTALL_LOG"
  run bash scripts/savia-bootstrap-log.sh write paso 0 marker
  [ "$status" -eq 0 ]
  [[ "$output" != logged:* ]]
  [[ "$output" == *degradado* ]]
}

@test "status: cola corrupta sale != 0 y lo dice" {
  H="$T/h4"; mkdir -p "$H/.savia"
  echo '{roto' > "$H/.savia/work-queue.json"
  HOME="$H" run bash scripts/savia-status.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"Error leyendo cola"* ]]
}

@test "trace: el array de asignación vacío es seguro en bash < 4.4" {
  # bash 3.2/4.3 con set -u abortan en "${arr[@]}" vacío; exige la forma protegida.
  ! grep -qE 'env "\$\{env_assign\[@\]\}"' scripts/savia-trace.sh
  grep -qF '${env_assign[@]+"${env_assign[@]}"}' scripts/savia-trace.sh
}

@test "trace: start con emisor ausente también señala degradado" {
  W="$T/ws3"; mkdir -p "$W/scripts"
  CLAUDE_PROJECT_DIR="$W" run --separate-stderr bash scripts/savia-trace.sh start e.x
  [ "$status" -eq 0 ]
  [[ "$stderr" == *degradad* ]]
}

@test "watch: el mensaje distingue directorio symlink de log symlink" {
  H="$T/h5"; mkdir -p "$T/ext2"; ln -s "$T/ext2" "$H"
  HOME="$H" run timeout 3 bash scripts/savia-watch.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"directorio"* ]]
}
