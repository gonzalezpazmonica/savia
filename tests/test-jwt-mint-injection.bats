#!/usr/bin/env bats
# Ref: docs/evidence/barridos/20261127-barrido-interpolacion.md (scripts/jwt-mint.sh:67,138,232,261)
# y docs/evidence/barridos/20261127-barrido-aritmetica.md (jwt-mint.sh:228, ttl).
# El payload del JWT se montaba con printf: --scope 'read","scope":"admin' firmaba un token con
# scope admin (la última clave gana). --ttl entraba en $(( )) sin validar, y key_prefix, name y
# scope iban sin escapar dentro del SQL de sqlite3.

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/jwt-mint.sh"

setup() {
  command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 CLI not installed"
  TMP_DIR="$(mktemp -d)"
  export PROJECT_ROOT="$TMP_DIR"
  mkdir -p "$TMP_DIR/.savia"
  bash "$SCRIPT" init >/dev/null
  PREFIX="$(bash "$SCRIPT" create --name "agente" --scope "read" | awk '/key_prefix:/{print $2}')"
}
teardown() { [[ -n "${TMP_DIR:-}" ]] && rm -rf "$TMP_DIR"; }

payload_of() {  # payload_of <jwt> → JSON del payload
  local p; p="$(cut -d. -f2 <<<"$1" | tr '_-' '/+')"
  while (( ${#p} % 4 )); do p="$p="; done
  printf '%s' "$p" | base64 -d
}

@test "inyección: --scope con comillas no firma un token con otra clave scope" {
  run bash "$SCRIPT" mint "$PREFIX" --scope 'read","scope":"admin'
  if [ "$status" -eq 0 ]; then
    [ "$(payload_of "$output" | jq -r .scope)" = 'read","scope":"admin' ]
  fi
  [[ "$(payload_of "${output:-x.e30.x}" 2>/dev/null | jq -r .scope 2>/dev/null)" != admin ]]
}

@test "inyección: --ttl con HOME[\$(orden)] no ejecuta nada y no emite token" {
  run bash "$SCRIPT" mint "$PREFIX" --ttl "HOME[\$(touch $TMP_DIR/PWN)]"
  [ ! -e "$TMP_DIR/PWN" ]
  [ "$status" -ne 0 ]
  [[ "$output" != *.*.* ]]
}

@test "inválido: --ttl negativo o cero se rechaza" {
  run bash "$SCRIPT" mint "$PREFIX" --ttl -100
  [ "$status" -ne 0 ]
  run bash "$SCRIPT" mint "$PREFIX" --ttl 0
  [ "$status" -ne 0 ]
}

@test "inyección: key_prefix con SQL no encuentra otra clave activa" {
  run bash "$SCRIPT" mint "x' OR status='active' --"
  [ "$status" -ne 0 ]
  [[ "$output" != *.*.* ]]
}

@test "inyección: --name con comilla simple se guarda literal, sin romper el INSERT" {
  run bash "$SCRIPT" create --name "o'brien', 'x', 'admin', 'z', 'active'); --"
  [ "$status" -eq 0 ]
  run sqlite3 "$TMP_DIR/.savia/api-keys.db" "SELECT count(*) FROM api_keys WHERE scope='admin';"
  [ "$output" = 0 ]
  run sqlite3 "$TMP_DIR/.savia/api-keys.db" "SELECT name FROM api_keys WHERE name LIKE 'o''brien%';"
  [ "$output" = "o'brien', 'x', 'admin', 'z', 'active'); --" ]
}

@test "inyección: --json con --name entrecomillado emite JSON válido" {
  run bash "$SCRIPT" --json create --name 'a"b\c'
  [ "$status" -eq 0 ]
  [ "$(jq -r .data.name <<<"$output")" = 'a"b\c' ]
}

@test "positivo: mint normal con --scope y --ttl válidos" {
  run bash "$SCRIPT" mint "$PREFIX" --scope read --ttl 300
  [ "$status" -eq 0 ]
  [ "$(payload_of "$output" | jq -r .scope)" = read ]
  p="$(payload_of "$output")"
  [ "$(jq -r '.exp - .iat' <<<"$p")" = 300 ]
}
