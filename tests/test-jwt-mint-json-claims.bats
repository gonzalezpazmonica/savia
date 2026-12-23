#!/usr/bin/env bats
# Ref: L5 (JSON construido con printf) en scripts/jwt-mint.sh y scripts/enterprise/jwt-mint.sh.
# Ref: docs/evidence/mutacion/pr1701-jwt-mint.md (auditoría de mutación de #1701).
#
# Cada productor de JSON recibe `a"b\c` y `x","scope":"admin` en cada campo de dato: el JSON debe
# ser válido, el valor volver intacto y no aparecer ninguna clave añadida. Para valores normales el
# token no cambia: se compara con un token de referencia generado con reloj y clave fijos.

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/jwt-mint.sh"
ENT="${BATS_TEST_DIRNAME}/../scripts/enterprise/jwt-mint.sh"
NOW_FIXED=1700000000

setup() {
  TMP_DIR="$(mktemp -d)"
  STUB="$TMP_DIR/bin"; mkdir -p "$STUB"
  # date +%s fijo; el resto de usos de date va al real.
  REAL_DATE="$(command -v date)"
  cat > "$STUB/date" <<EOF
#!/usr/bin/env bash
if [[ "\${!#}" == "+%s" ]]; then echo $NOW_FIXED; exit 0; fi
exec "$REAL_DATE" "\$@"
EOF
  # psql: la verificación devuelve \$STUB_ROW; el registro del mint, un id.
  cat > "$STUB/psql" <<'EOF'
#!/usr/bin/env bash
sql="${!#}"
printf '%s\n' "$sql" >> "$STUB_LOG"
if [[ "$sql" == *api_key_verify* ]]; then printf '%s\n' "$STUB_ROW"; else echo mint-1; fi
EOF
  chmod +x "$STUB/date" "$STUB/psql"
  export PATH="$STUB:$PATH" STUB_LOG="$TMP_DIR/psql.log"
  export STUB_ROW="11111111-1111-1111-1111-111111111111|tenant-1|t"
  export SAVIA_ENTERPRISE_DSN="postgres://stub" JWT_SIGNING_KEY="clave-de-prueba-de-32-bytes-0000"
  unset SAVIA_AGENT_ID SAVIA_SESSION_ID
  export PROJECT_ROOT="$TMP_DIR"
  mkdir -p "$TMP_DIR/.savia"
}
teardown() { [[ -n "${TMP_DIR:-}" ]] && rm -rf "$TMP_DIR"; }

payload_of() {  # payload_of <jwt> → JSON del payload
  local p; p="$(cut -d. -f2 <<<"$1" | tr '_-' '/+')"
  while (( ${#p} % 4 )); do p="$p="; done
  printf '%s' "$p" | base64 -d
}
header_of() {
  local p; p="$(cut -d. -f1 <<<"$1" | tr '_-' '/+')"
  while (( ${#p} % 4 )); do p="$p="; done
  printf '%s' "$p" | base64 -d
}
ent_keys='["agent_id","exp","iat","scope","session_id","tenant_id"]'

need_sqlite() { command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 CLI not installed"; }

# Clave fija para que el token sea reproducible: hash = sha256 de una clave conocida.
seed_key() {  # seed_key <prefix> <scope>
  bash "$SCRIPT" init >/dev/null
  sqlite3 "$TMP_DIR/.savia/api-keys.db" \
    "INSERT INTO api_keys VALUES ('$1', '$(printf 'k%.0s' {1..64} | openssl dgst -sha256 | awk '{print $2}')', 'ref', '$2', '2026-01-01T00:00:00Z', 'active');"
}

# ── scripts/enterprise/jwt-mint.sh: claims del token ────────────────────────────

ent_mint() { bash "$ENT" --key k "$@"; }

@test "enterprise: --agent-id con comillas y barra vuelve intacto, sin claims añadidos" {
  for v in 'a"b\c' 'x","scope":"admin'; do
    run ent_mint --scope read --agent-id "$v"
    [ "$status" -eq 0 ]
    p="$(payload_of "$output")"
    jq -e . <<<"$p" >/dev/null
    [ "$(jq -r .agent_id <<<"$p")" = "$v" ]
    [ "$(jq -c 'keys' <<<"$p")" = "$ent_keys" ]
    [ "$(jq -c .scope <<<"$p")" = '["read"]' ]
  done
}

@test "enterprise: --session-id con comillas y barra vuelve intacto, sin claims añadidos" {
  for v in 'a"b\c' 'x","scope":"admin'; do
    run ent_mint --scope read --session-id "$v"
    [ "$status" -eq 0 ]
    p="$(payload_of "$output")"
    jq -e . <<<"$p" >/dev/null
    [ "$(jq -r .session_id <<<"$p")" = "$v" ]
    [ "$(jq -c 'keys' <<<"$p")" = "$ent_keys" ]
    [ "$(jq -c .scope <<<"$p")" = '["read"]' ]
  done
}

@test "enterprise: SAVIA_AGENT_ID por entorno con barra final no rompe el JSON" {
  SAVIA_AGENT_ID='a\' SAVIA_SESSION_ID='","exp":9999999999,"x":"' run ent_mint --scope read
  [ "$status" -eq 0 ]
  p="$(payload_of "$output")"
  [ "$(jq -r .agent_id <<<"$p")" = 'a\' ]
  [ "$(jq -r .session_id <<<"$p")" = '","exp":9999999999,"x":"' ]
  [ "$(jq -r '.exp - .iat' <<<"$p")" = 900 ]
  [ "$(jq -c 'keys' <<<"$p")" = "$ent_keys" ]
}

@test "enterprise: elemento de --scope con comillas y barra vuelve intacto" {
  run ent_mint --scope 'a"b\c'
  [ "$status" -eq 0 ]
  p="$(payload_of "$output")"
  [ "$(jq -c .scope <<<"$p")" = '["a\"b\\c"]' ]
  [ "$(jq -c 'keys' <<<"$p")" = "$ent_keys" ]
}

@test "enterprise: --scope con barra final no convierte el array en claims propios" {
  # awk escapaba " pero no \: 'x\' + ',"admin' cerraba la cadena con la comilla escapada.
  run ent_mint --scope 'x\,],"scope":["admin"],"exp":9999999999,"y":["'
  [ "$status" -eq 0 ]
  p="$(payload_of "$output")"
  jq -e . <<<"$p" >/dev/null
  [ "$(jq -c 'keys' <<<"$p")" = "$ent_keys" ]
  [ "$(jq -c .scope <<<"$p")" = '["x\\","]","\"scope\":[\"admin\"]","\"exp\":9999999999","\"y\":[\""]' ]
  [ "$(jq -r '.exp - .iat' <<<"$p")" = 900 ]
}

@test "enterprise: --scope 'x\",\"scope\":\"admin' se reparte por comas y cada trozo vuelve intacto" {
  run ent_mint --scope 'x","scope":"admin'
  [ "$status" -eq 0 ]
  p="$(payload_of "$output")"
  [ "$(jq -c .scope <<<"$p")" = '["x\"","\"scope\":\"admin"]' ]
  [ "$(jq -c 'keys' <<<"$p")" = "$ent_keys" ]
}

@test "enterprise: el scope firmado es el mismo reparto que se comprueba en SQL (comas, saltos, espacios)" {
  run ent_mint --scope $' a ,,b\t,\nc , '
  [ "$status" -eq 0 ]
  p="$(payload_of "$output")"
  [ "$(jq -c .scope <<<"$p")" = '["a","b","c"]' ]
  grep -qF "ARRAY['a','b','c']::text[]" "$STUB_LOG"
}

@test "enterprise: tenant_id devuelto por la base con comillas vuelve intacto" {
  STUB_ROW='kid|t"x\y|t' run ent_mint --scope read
  [ "$status" -eq 0 ]
  p="$(payload_of "$output")"
  [ "$(jq -r .tenant_id <<<"$p")" = 't"x\y' ]
  [ "$(jq -c 'keys' <<<"$p")" = "$ent_keys" ]
}

@test "enterprise: token de referencia con valores normales no cambia" {
  run ent_mint --scope 'azure-devops:read, github:write' --ttl 600 --agent-id agente-1 --session-id ses-1
  [ "$status" -eq 0 ]
  [ "$(header_of "$output")" = '{"alg":"HS256","typ":"JWT"}' ]
  [ "$(payload_of "$output")" = '{"tenant_id":"tenant-1","agent_id":"agente-1","session_id":"ses-1","scope":["azure-devops:read","github:write"],"iat":1700000000,"exp":1700000600}' ]
  [ "$(printf %s "$output" | sha256sum | cut -d" " -f1)" = 6aca8bc01a0a930c0fce5041d208af42b1d83ff8cccaedca85c9dd993de0754e ]
}

@test "enterprise: sin agente ni sesión, cadenas vacías como antes" {
  run ent_mint --scope read
  [ "$status" -eq 0 ]
  [ "$(payload_of "$output")" = '{"tenant_id":"tenant-1","agent_id":"","session_id":"","scope":["read"],"iat":1700000000,"exp":1700000900}' ]
}

@test "enterprise: --scope solo de comas firma un array vacío" {
  run ent_mint --scope ' , '
  [ "$status" -eq 0 ]
  [ "$(jq -c .scope <<<"$(payload_of "$output")")" = '[]' ]
}

# ── scripts/jwt-mint.sh: sobres JSON ──────────────────────────────────────────

@test "jwt-mint list --json con la tabla vacía emite JSON válido con data []" {
  need_sqlite
  bash "$SCRIPT" init >/dev/null
  run bash "$SCRIPT" --json list
  [ "$status" -eq 0 ]
  [ "$(jq -c . <<<"$output")" = '{"ok":true,"data":[]}' ]
}

@test "jwt-mint list --json: nombres con comillas vuelven intactos, sin claves añadidas" {
  need_sqlite
  bash "$SCRIPT" init >/dev/null
  bash "$SCRIPT" create --name 'a"b\c' >/dev/null
  bash "$SCRIPT" create --name 'x","scope":"admin' >/dev/null
  run bash "$SCRIPT" --json list
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.data[].name] | sort' <<<"$output")" = '["a\"b\\c","x\",\"scope\":\"admin"]' ]
  [ "$(jq -c '[.data[].scope] | unique' <<<"$output")" = '["read"]' ]
  [ "$(jq -c '[.data[] | keys] | unique' <<<"$output")" = '[["created_at","key_prefix","name","scope","status"]]' ]
  [ "$(jq -c 'keys' <<<"$output")" = '["data","ok"]' ]
}

@test "jwt-mint list sin --json mantiene la salida en columnas" {
  need_sqlite
  bash "$SCRIPT" init >/dev/null
  bash "$SCRIPT" create --name agente >/dev/null
  run bash "$SCRIPT" list
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == key_prefix* ]]
  [[ "$output" == *agente* ]]
}

@test "jwt-mint list --json: si sqlite falla, sobre válido con data [] y sin texto de error dentro" {
  need_sqlite
  printf 'no es una base\n' > "$TMP_DIR/.savia/api-keys.db"
  chmod 600 "$TMP_DIR/.savia/api-keys.db"   # la base debe ser privada; aquí falla sqlite, no los permisos
  run bash "$SCRIPT" --json list
  [ "$(jq -c . <<<"$output")" = '{"ok":true,"data":[]}' ]
}

@test "jwt-mint create --json: el nombre con comillas vuelve intacto, sin claves añadidas" {
  need_sqlite
  bash "$SCRIPT" init >/dev/null
  for v in 'a"b\c' 'x","scope":"admin'; do
    run bash "$SCRIPT" --json create --name "$v"
    [ "$status" -eq 0 ]
    [ "$(jq -r .data.name <<<"$output")" = "$v" ]
    [ "$(jq -r .data.scope <<<"$output")" = read ]
    [ "$(jq -c '.data | keys' <<<"$output")" = '["key","key_prefix","name","scope"]' ]
  done
}

@test "jwt-mint mint: --scope con comillas o barra se rechaza sin token ni fila de auditoría" {
  need_sqlite
  seed_key abcdef01 read
  for v in 'a"b\c' 'x","scope":"admin' 'a b' 'a|b'; do
    run bash "$SCRIPT" mint abcdef01 --scope "$v"
    [ "$status" -ne 0 ]
    [[ "$output" != *.*.* ]]
  done
  [ "$(sqlite3 "$TMP_DIR/.savia/api-keys.db" 'SELECT count(*) FROM api_key_mints;')" = 0 ]
}

@test "jwt-mint mint: los caracteres permitidos de --scope pasan y vuelven intactos" {
  need_sqlite
  seed_key abcdef01 read
  run bash "$SCRIPT" mint abcdef01 --scope 'Az09:._,*-'
  [ "$status" -eq 0 ]
  [ "$(payload_of "$output" | jq -r .scope)" = 'Az09:._,*-' ]
  run bash "$SCRIPT" mint abcdef01 --scope "$(printf 'a%.0s' {1..128})"
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" mint abcdef01 --scope "$(printf 'a%.0s' {1..129})"
  [ "$status" -ne 0 ]
}

@test "jwt-mint mint: key_prefix fuera de 8 hex se rechaza" {
  need_sqlite
  seed_key abcdef01 read
  for v in 'abcdef0' 'abcdef012' 'ABCDEF01' 'xabcdef01' 'abcdef01x' 'abcdef0"'; do
    run bash "$SCRIPT" mint "$v"
    [ "$status" -ne 0 ]
    [[ "$output" != *.*.* ]]
  done
}

@test "jwt-mint mint: --ttl acotado a 1..9999999 sin cero inicial" {
  need_sqlite
  seed_key abcdef01 read
  for v in 0 01 10000000 '1x' 'x1' ''; do
    run bash "$SCRIPT" mint abcdef01 --ttl "$v"
    [ "$status" -ne 0 ]
  done
  run bash "$SCRIPT" mint abcdef01 --ttl 9999999
  [ "$status" -eq 0 ]
  [ "$(payload_of "$output" | jq -r '.exp - .iat')" = 9999999 ]
  run bash "$SCRIPT" mint abcdef01 --ttl 1
  [ "$status" -eq 0 ]
}

@test "jwt-mint --json: errores con comillas salen como JSON válido con el mensaje intacto" {
  need_sqlite
  run bash "$SCRIPT" --json create
  [ "$status" -ne 0 ]
  [ "$(jq -c . <<<"$output")" = '{"ok":false,"error":"missing --name"}' ]
  run bash "$SCRIPT" --json create --name n --scope 'a"b'
  [ "$status" -ne 0 ]
  [ "$(jq -r .ok <<<"$output")" = false ]
}

@test "jwt-mint mint: token de referencia con valores normales no cambia" {
  need_sqlite
  seed_key abcdef01 'read,write'
  run bash "$SCRIPT" mint abcdef01 --ttl 300
  [ "$status" -eq 0 ]
  [ "$(payload_of "$output")" = '{"sub":"abcdef01","scope":"read,write","iat":1700000000,"exp":1700000300}' ]
  [ "$(printf %s "$output" | sha256sum | cut -d" " -f1)" = a3e306243e7ac7ce55657bace162fdf1f7fd7fbdd3c8b2ce74e7c1705e7ba755 ]
  run bash "$SCRIPT" --json mint abcdef01 --ttl 300 --scope read
  [ "$status" -eq 0 ]
  [ "$(jq -c 'del(.data.jwt)' <<<"$output")" = '{"ok":true,"data":{"expires_at":"2023-11-14T22:18:20Z","scope":"read"}}' ]
  [ "$(sqlite3 "$TMP_DIR/.savia/api-keys.db" "SELECT scope||'|'||ttl||'|'||expires_at FROM api_key_mints ORDER BY rowid DESC LIMIT 1;")" = 'read|300|2023-11-14T22:18:20Z' ]
}

@test "jwt-mint revoke --json: sobre válido y la clave ya no firma" {
  need_sqlite
  seed_key abcdef01 read
  run bash "$SCRIPT" --json revoke abcdef01
  [ "$status" -eq 0 ]
  [ "$(jq -c . <<<"$output")" = '{"ok":true,"data":{"key_prefix":"abcdef01","status":"revoked"}}' ]
  run bash "$SCRIPT" mint abcdef01
  [ "$status" -ne 0 ]
  run bash "$SCRIPT" revoke 'abcdef0"'
  [ "$status" -ne 0 ]
}

# ── mutantes de la auditoría (docs/evidence/mutacion/pr1701-jwt-mint.md) ───────

@test "jwt-mint mint: scope guardado en la base con comillas se firma intacto, sin claims añadidos" {
  need_sqlite
  seed_key abcdef01 'x","scope":"admin'
  run bash "$SCRIPT" mint abcdef01
  [ "$status" -eq 0 ]
  p="$(payload_of "$output")"
  [ "$(jq -r .scope <<<"$p")" = 'x","scope":"admin' ]
  [ "$(jq -c keys <<<"$p")" = '["exp","iat","scope","sub"]' ]
  run bash "$SCRIPT" --json mint abcdef01
  [ "$status" -eq 0 ]
  [ "$(jq -r .data.scope <<<"$output")" = 'x","scope":"admin' ]
  [ "$(jq -c '.data | keys' <<<"$output")" = '["expires_at","jwt","scope"]' ]
}

@test "jwt-mint mint: scope guardado con comilla simple llega intacto a la fila de auditoría" {
  need_sqlite
  seed_key abcdef01 "o''k"   # literal SQL: se guarda o'k
  run bash "$SCRIPT" mint abcdef01
  [ "$status" -eq 0 ]
  [ "$(sqlite3 "$TMP_DIR/.savia/api-keys.db" 'SELECT scope FROM api_key_mints;')" = "o'k" ]
}

@test "jwt-mint --json: estado de la clave con comillas en la base da un error JSON válido" {
  need_sqlite
  seed_key abcdef01 read
  sqlite3 "$TMP_DIR/.savia/api-keys.db" "UPDATE api_keys SET status='x\"y\\z';"
  run bash "$SCRIPT" --json mint abcdef01
  [ "$status" -ne 0 ]
  [ "$(jq -r .error <<<"$output")" = "key 'abcdef01' is x\"y\\z" ]
}

@test "jwt-mint create: si la base no admite el INSERT, falla sin entregar la clave" {
  need_sqlite
  printf 'no es una base\n' > "$TMP_DIR/.savia/api-keys.db"
  chmod 600 "$TMP_DIR/.savia/api-keys.db"   # la base debe ser privada; aquí falla sqlite, no los permisos
  run bash "$SCRIPT" create --name agente
  [ "$status" -ne 0 ]
  [[ "$output" != *key:* ]]
}

@test "jwt-mint revoke: key_prefix con SQL no revoca otras claves" {
  need_sqlite
  seed_key abcdef01 read
  run bash "$SCRIPT" revoke "x' OR '1'='1"
  [ "$status" -ne 0 ]
  [ "$(sqlite3 "$TMP_DIR/.savia/api-keys.db" 'SELECT status FROM api_keys;')" = active ]
}

@test "jwt-mint mint: key_prefix con SQL que empieza o acaba en 8 hex no firma con otra clave" {
  need_sqlite
  seed_key abcdef01 read
  sqlite3 "$TMP_DIR/.savia/api-keys.db" "INSERT INTO api_keys VALUES ('12345678', 'ff', 'otra', 'admin', 'x', 'active');"
  for v in "zz' OR key_prefix='12345678' AND 'x'<>'abcdef01" "abcdef01' AND 'a'='a"; do
    run bash "$SCRIPT" mint "$v"
    [ "$status" -ne 0 ]
    [[ "$output" != *.*.* ]]
  done
  [ "$(sqlite3 "$TMP_DIR/.savia/api-keys.db" 'SELECT count(*) FROM api_key_mints;')" = 0 ]
}

@test "jwt-mint mint y revoke: prefijo corto o en mayúsculas falla por formato, no por no encontrado" {
  need_sqlite
  seed_key abcdef01 read
  for cmd in mint revoke; do
    for v in 'abcdef0' 'a' 'ABCDEF01' 'Abcdef01'; do
      run bash "$SCRIPT" --json "$cmd" "$v"
      [ "$status" -ne 0 ]
      [ "$(jq -r .error <<<"$output")" = 'invalid key_prefix (8 hex chars)' ]
    done
  done
  [ "$(sqlite3 "$TMP_DIR/.savia/api-keys.db" 'SELECT status FROM api_keys;')" = active ]
}

stub_jq_fails_on() {  # stub_jq_fails_on <texto del filtro>: jq falla si el filtro lo contiene
  local real; real="$(command -v jq)"
  cat > "$STUB/jq" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do [[ "\$a" == *'$1'* ]] && exit 5; done
exec "$real" "\$@"
EOF
  chmod +x "$STUB/jq"
}

@test "jwt-mint mint: si jq no puede montar el payload, no firma ni audita" {
  need_sqlite
  seed_key abcdef01 read
  stub_jq_fails_on 'sub:$sub'
  run bash "$SCRIPT" mint abcdef01
  [ "$status" -ne 0 ]
  [[ "$output" != *.*.* ]]
  [ "$(sqlite3 "$TMP_DIR/.savia/api-keys.db" 'SELECT count(*) FROM api_key_mints;')" = 0 ]
}

@test "enterprise: si jq no puede montar el payload, no firma ni registra" {
  stub_jq_fails_on '"tenant_id":$tenant'
  run ent_mint --scope read
  [ "$status" -ne 0 ]
  [[ "$output" != *.*.* ]]
  ! grep -q api_key_record_mint "$STUB_LOG"
}

@test "jwt-mint list --json: sqlite que falla a medias no deja JSON roto" {
  need_sqlite
  bash "$SCRIPT" init >/dev/null
  printf '#!/usr/bin/env bash\nprintf %s\nexit 1\n' "'[{\"key_prefix\":'" > "$STUB/sqlite3"
  chmod +x "$STUB/sqlite3"
  run bash "$SCRIPT" --json list
  [ "$(jq -c . <<<"$output")" = '{"ok":true,"data":[]}' ]
}

# ── enterprise: bytes no UTF-8 (revisión r1, P2) ────────────────────────────────
# jq --arg cambia los bytes UTF-8 inválidos por U+FFFD: el token diría otra cosa que la base.
# Se rechaza la entrada antes de verificar la clave, firmar o registrar.

@test "enterprise: --agent-id, --session-id o --scope con bytes no UTF-8 se rechazan sin token ni registro" {
  bad=$'x\xffy'
  for flag in --agent-id --session-id --scope; do
    : > "$STUB_LOG"
    if [[ "$flag" == --scope ]]; then run ent_mint --scope "$bad"
    else run ent_mint --scope read "$flag" "$bad"; fi
    [ "$status" -eq 2 ]
    [[ "$output" == *"$flag"*UTF-8* ]]
    [[ "$output" != *eyJ* ]]
    [ "$(grep -c -e api_key_record_mint -e api_key_verify "$STUB_LOG")" -eq 0 ]
  done
}

@test "enterprise: SAVIA_AGENT_ID por entorno con bytes no UTF-8 se rechaza" {
  SAVIA_AGENT_ID=$'a\xc3' run ent_mint --scope read
  [ "$status" -eq 2 ]
  [[ "$output" != *eyJ* ]]
}

@test "enterprise: UTF-8 válido multibyte en agente, sesión y scope vuelve intacto" {
  run ent_mint --scope 'lectura:año' --agent-id 'ñandú' --session-id 'sesión-€'
  [ "$status" -eq 0 ]
  p="$(payload_of "$output")"
  [ "$(jq -r .agent_id <<<"$p")" = 'ñandú' ]
  [ "$(jq -r .session_id <<<"$p")" = 'sesión-€' ]
  [ "$(jq -c .scope <<<"$p")" = '["lectura:año"]' ]
}

@test "enterprise: --agent-id UTF-8 con salto de línea final no se toma por no UTF-8" {
  run ent_mint --scope read --agent-id $'a\n'
  [ "$status" -eq 0 ]
  p="$(payload_of "$output")"
  [ "$(jq .agent_id <<<"$p")" = '"a\n"' ]
}

@test "enterprise: sin jq sale con 5 y lo dice, no lo confunde con un dato no UTF-8" {
  nojq="$TMP_DIR/nojq"; mkdir -p "$nojq"
  for b in dirname openssl; do ln -s "$(command -v "$b")" "$nojq/$b"; done
  ln -s "$STUB/psql" "$nojq/psql"
  run env PATH="$nojq" "$(command -v bash)" "$ENT" --key k --scope read --agent-id ag
  [ "$status" -eq 5 ]
  [[ "$output" == *"jq not found"* ]]
  [[ "$output" != *UTF-8* ]]
}
