#!/usr/bin/env bats
# scripts/notify.sh no puede afirmar una entrega que no ha ocurrido.
# PATH cerrado con binarios simulados: nunca sale un aviso real.
# Ref: docs/specs/SE-406-whatsapp-operator-channel.spec.md (canales aceptados sin envío)
set -uo pipefail

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/notify.sh"
  TMP="$(mktemp -d)"
  BIN="$TMP/bin"; mkdir -p "$BIN"
  ln -s "$(command -v cat)" "$BIN/cat"
  BASH_BIN="$(command -v bash)"
  export SENT="$TMP/sent"
}

teardown() { rm -rf "$TMP"; }

stub() {  # stub <nombre> <código de salida>: registra cada argumento en su línea
  printf '#!%s\nprintf "%%s\\n" "%s" "$@" >> "$SENT"\nexit %s\n' "$BASH_BIN" "$1" "$2" > "$BIN/$1"
  chmod +x "$BIN/$1"
}
notify() { run env PATH="$BIN" "$BASH_BIN" "$SCRIPT" "$@" </dev/null; }

@test "canales sin implementar: error, lo dicen y no envían nada" {
  stub notify-send 0
  for ch in slack nctalk whatsapp email; do
    notify --channel "$ch" --message prueba
    [ "$status" -eq 1 ]
    [[ "$output" == *"'$ch' no está implementado"* ]]
    [ ! -e "$SENT" ]
  done
}

@test "canal desktop y llamada sin canal: entregan por notify-send con exit 0" {
  stub notify-send 0
  notify --channel desktop --message uno
  [ "$status" -eq 0 ]
  notify Titulo dos
  [ "$status" -eq 0 ]
  grep -qx uno "$SENT"
  grep -qx dos "$SENT"
}

@test "sin notify-send ni osascript: respaldo de terminal con exit 0" {
  notify Titulo hola
  [ "$status" -eq 0 ]
  [[ "$output" == *"[Titulo] hola"* ]]
}

@test "notify-send falla: respaldo de terminal, exit distinto de 0 y no da por entregado" {
  stub notify-send 1
  notify Titulo hola
  [ "$status" -ne 0 ]
  [[ "$output" == *"[Titulo] hola"* ]]
  [[ "$output" == *"NO entregado"* ]]
}

@test "osascript falla: respaldo de terminal, exit distinto de 0 y no da por entregado" {
  stub osascript 1
  notify Titulo hola
  [ "$status" -ne 0 ]
  [[ "$output" == *"[Titulo] hola"* ]]
  [[ "$output" == *"NO entregado"* ]]
}

@test "osascript: comillas en título y mensaje viajan como argumentos, no cambian el programa" {
  stub osascript 0
  notify Titulo hola
  [ "$status" -eq 0 ]
  # el programa es todo lo anterior a «--»; debe ser idéntico sea cual sea el texto
  local base evil msg='x" & (do shell script "id") & "' title='t" \ "'
  base="$(sed '/^--$/,$d' "$SENT")"
  : > "$SENT"
  notify "$title" "$msg"
  [ "$status" -eq 0 ]
  evil="$(sed '/^--$/,$d' "$SENT")"
  [ "$base" = "$evil" ]
  [[ "$base" == *"on run argv"* ]]
  [ "$(sed '1,/^--$/d' "$SENT")" = "$msg"$'\n'"$title" ]
}

@test "mensaje empty (boundary): error de uso y no envía nada" {
  stub notify-send 0
  for args in "solo-titulo" "--message=" ""; do
    notify ${args:+"$args"}
    [ "$status" -eq 1 ]
    [[ "$output" == *"Usage:"* ]]
    [ ! -e "$SENT" ]
  done
  notify Titulo ""
  [ "$status" -eq 1 ]
  [ ! -e "$SENT" ]
}

@test "--channel empty o nonexistent: error, lo dice y no envía nada" {
  stub notify-send 0
  notify --channel "" --message prueba
  [ "$status" -eq 1 ]
  [[ "$output" == *"non-empty"* ]]
  [ ! -e "$SENT" ]
  notify --channel telegrama --message prueba
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown channel type 'telegrama'"* ]]
  [ ! -e "$SENT" ]
}

@test "opción final sin argumento (no arg): error y no envía nada" {
  stub notify-send 0
  for opt in --channel --urgency --message; do
    notify Titulo hola "$opt"
    [ "$status" -ne 0 ]
    [ ! -e "$SENT" ]
  done
}

@test "texto que empieza por guion (boundary): notify-send lo recibe como texto, no como opción" {
  stub notify-send 0
  notify -t --message "-x pendiente"
  [ "$status" -eq 0 ]
  [ "$(sed '1,/^--$/d' "$SENT")" = "-t"$'\n'"-x pendiente" ]
}
