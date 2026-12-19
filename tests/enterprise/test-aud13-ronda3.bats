#!/usr/bin/env bats
# Ronda 3 (revisión sonora HOLD): purga, búsqueda, redacción y informe por tenant.
# Los tests "pg:" usan un Postgres efímero (initdb en un directorio temporal).
# Sin binarios de Postgres (PG_BIN o initdb en PATH) se saltan con motivo.

setup() {
  T="$(mktemp -d)"
  R="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  mkdir -p "$T/bin"
  cat > "$T/bin/psql" <<'PSQL'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$PSQL_LOG"
echo "PGOPTIONS=${PGOPTIONS:-}" >> "$PSQL_LOG"
PSQL
  chmod +x "$T/bin/psql"
  export PSQL_LOG="$T/psql.log" SAVIA_ENTERPRISE_DSN="postgres://x/y"
  FAKEPATH="$T/bin:$PATH"
  PATH="$FAKEPATH"
}
teardown() {
  pg_ctl -D "$T/pgdata" -m immediate stop >/dev/null 2>&1 || true
  rm -rf "$T"
}

pg_start() {
  local bin="${PG_BIN:-}"
  if [ -z "$bin" ] && command -v initdb >/dev/null 2>&1; then bin="$(dirname "$(command -v initdb)")"; fi
  if [ -z "$bin" ] || [ ! -x "$bin/initdb" ]; then skip "sin binarios de Postgres (PG_BIN o initdb)"; fi
  PATH="$bin:${PATH#"$T/bin":}"
  mkdir -p "$T/sock"
  initdb -D "$T/pgdata" -A trust >/dev/null 2>&1
  pg_ctl -D "$T/pgdata" -o "-c listen_addresses='' -c unix_socket_directories=$T/sock -c port=55432" -l "$T/pg.log" -w start >/dev/null
  PGC="host=$T/sock port=55432"
  psql "$PGC dbname=postgres" -qAt -c "CREATE DATABASE savia" >/dev/null
  psql "$PGC dbname=postgres" -qAt -c "CREATE ROLE own LOGIN CREATEROLE" >/dev/null
  psql "$PGC dbname=postgres" -qAt -c "CREATE ROLE app LOGIN" >/dev/null
  psql "$PGC dbname=postgres" -qAt -c "CREATE ROLE rdr LOGIN" >/dev/null
  psql "$PGC dbname=savia" -qAt -c "GRANT ALL ON SCHEMA public TO own" >/dev/null
  cat > "$T/schema.sql" <<'SQL'
CREATE TABLE tenants(id serial primary key, tenant_id uuid, name text, author text, api_key text, cfg jsonb);
CREATE TABLE projects(id serial primary key, tenant_id uuid);
CREATE TABLE billing_invoices(id serial primary key, tenant_id uuid);
CREATE TABLE agent_sessions(id serial primary key, tenant_id uuid);
CREATE TABLE api_keys(id serial primary key, tenant_id uuid, key_hash text);
SQL
  psql "$PGC dbname=savia user=own" -q -v ON_ERROR_STOP=1 -f "$T/schema.sql" >/dev/null
  psql "$PGC dbname=savia user=own" -q -v ON_ERROR_STOP=1 -f "$R/scripts/enterprise/audit-trigger.sql" >/dev/null 2>&1
  psql "$PGC dbname=postgres" -qAt -c "GRANT savia_audit_reader TO rdr" >/dev/null
  { psql "$PGC dbname=postgres" -qAt -c "GRANT savia_audit_purger TO own WITH SET TRUE" || psql "$PGC dbname=postgres" -qAt -c "GRANT savia_audit_purger TO own"; } >/dev/null 2>&1
  psql "$PGC dbname=savia user=own" -qAt -c "GRANT ALL ON ALL TABLES IN SCHEMA public TO app" >/dev/null
  psql "$PGC dbname=savia user=own" -qAt -c "GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO app" >/dev/null
  cat > "$T/seed.sql" <<'SQL'
INSERT INTO tenants(tenant_id,name,author,api_key,cfg) VALUES
 ('123e4567-e89b-12d3-a456-426614174000','acme','ana','sk-1','{"nested":{"client_secret":"s3"},"list":[{"refresh_token":"rt"}]}'),
 ('223e4567-e89b-12d3-a456-426614174000','beta','bob','sk-2','{}');
SQL
  psql "$PGC dbname=savia user=app" -q -v ON_ERROR_STOP=1 -f "$T/seed.sql" >/dev/null
}

mk_ws() {
  mkdir -p "$T/ws/scripts/enterprise" "$T/ws/docs/rules/domain/savia-enterprise"
  cp "$R/scripts/enterprise/audit-purge.sh" "$R/scripts/enterprise/audit-search.sh" \
     "$R/scripts/enterprise/compliance-evidence-collector.sh" "$R/scripts/enterprise/compliance-report-generator.sh" \
     "$T/ws/scripts/enterprise/"
  cp "$R/docs/rules/domain/savia-enterprise/audit-retention.md" "$T/ws/docs/rules/domain/savia-enterprise/"
}

@test "pg_find_bin: encuentra initdb en la instalación de paquete (/usr/lib/postgresql/<ver>/bin), la más nueva" {
  mkdir -p "$T/lib/9.6/bin" "$T/lib/16/bin" "$T/lib/14/bin"
  for v in 9.6 16 14; do printf '#!/bin/sh\n' > "$T/lib/$v/bin/initdb"; chmod +x "$T/lib/$v/bin/initdb"; done
  # initdb no está en PATH ni hay PG_BIN: solo el directorio de paquete lo ofrece
  run env -u PG_BIN PG_LIB_ROOT="$T/lib" PATH="$T/bin:/usr/bin:/bin" bash -c 'source "$1"; pg_find_bin' _ "$R/tests/enterprise/pg-helper.bash"
  [ "$status" -eq 0 ]
  [ "$output" = "$T/lib/16/bin" ]
}

@test "pg_find_bin: PG_BIN manda sobre el directorio de paquete y sin binarios devuelve error" {
  mkdir -p "$T/lib/16/bin" "$T/own"
  for d in "$T/lib/16/bin" "$T/own"; do printf '#!/bin/sh\n' > "$d/initdb"; chmod +x "$d/initdb"; done
  run env PG_BIN="$T/own" PG_LIB_ROOT="$T/lib" PATH="$T/bin:/usr/bin:/bin" bash -c 'source "$1"; pg_find_bin' _ "$R/tests/enterprise/pg-helper.bash"
  [ "$output" = "$T/own" ]
  run env -u PG_BIN PG_LIB_ROOT="$T/vacio" PATH="$T/bin:/usr/bin:/bin" bash -c 'source "$1"; pg_find_bin' _ "$R/tests/enterprise/pg-helper.bash"
  [ "$status" -ne 0 ]
}

@test "pg: la dueña sin superusuario purga por retención (FORCE RLS no la deja a 0)" {
  pg_start; mk_ws
  run env PGDATABASE="$PGC dbname=savia user=own" "$T/ws/scripts/enterprise/audit-purge.sh" --before 2999-01-01 --table tenants --confirm
  [ "$status" -eq 0 ]
  [[ "$output" == *"purged 2 rows"* ]]
  left="$(psql "$PGC dbname=savia" -qAt -c "SELECT count(*) FROM audit_log")"
  [ "$left" -eq 0 ]
}

@test "purga falla si borra menos filas de las contadas" {
  mk_ws
  cat > "$T/bin/psql" <<'PSQL'
#!/usr/bin/env bash
in="$(cat)"
if [[ "$in" == *"DELETE"* ]]; then echo 3; else echo 5; fi
PSQL
  run env PGDATABASE="x" "$T/ws/scripts/enterprise/audit-purge.sh" --before 2999-01-01 --table tenants --confirm
  [ "$status" -ne 0 ]
  [[ "$output" != *"OK: purged"* ]]
}

@test "audit-search exige --tenant uuid y no llama a psql si falta o es inválido" {
  run "$R/scripts/enterprise/audit-search.sh" --since 30d
  [ "$status" -eq 2 ]
  [ ! -s "$PSQL_LOG" ]
  run "$R/scripts/enterprise/audit-search.sh" --since 30d --tenant "x'; DROP TABLE t; --"
  [ "$status" -eq 2 ]
  [ ! -s "$PSQL_LOG" ]
}

@test "audit-search fija savia.tenant_id para la sesión de psql" {
  run "$R/scripts/enterprise/audit-search.sh" --since 30d --tenant 123e4567-e89b-12d3-a456-426614174000
  [ "$status" -eq 0 ]
  grep -q "savia.tenant_id=123e4567-e89b-12d3-a456-426614174000" "$PSQL_LOG"
}

@test "pg: el lector ve solo las filas de su tenant con audit-search" {
  pg_start; mk_ws
  run env SAVIA_ENTERPRISE_DSN="$PGC dbname=savia user=rdr" "$T/ws/scripts/enterprise/audit-search.sh" --since 30d --tenant 123e4567-e89b-12d3-a456-426614174000
  [ "$status" -eq 0 ]
  [[ "$output" == *"tenants"* ]]
  [[ "$output" == *"(1 row)"* ]]
}

@test "pg: redacción conserva author y redacta secretos anidados" {
  pg_start
  out="$(psql "$PGC dbname=savia" -qAt -c "SELECT new_row::text FROM audit_log WHERE new_row->>'name'='acme'")"
  [[ "$out" == *'"author": "ana"'* ]]
  [[ "$out" != *"sk-1"* ]]
  [[ "$out" != *"s3"* ]]
  [[ "$out" != *'"rt"'* ]]
}

@test "pg: un rol con GRANT ALL no puede forjar filas de rastro" {
  pg_start
  run psql "$PGC dbname=savia user=app" -qAt -v ON_ERROR_STOP=1 -c "INSERT INTO audit_log(table_name,record_id,operation) VALUES ('x','1','INSERT')"
  [ "$status" -ne 0 ]
}

@test "audit-trigger.sql: migración idempotente (reemplaza la política antigua)" {
  grep -q "DROP POLICY IF EXISTS audit_log_tenant_isolation" "$R/scripts/enterprise/audit-trigger.sql"
}

@test "informe: con dos tenants recoge la evidencia del tenant pedido" {
  mk_ws
  mkdir -p "$T/ws/docs/rules/domain" "$T/ws/.claude/enterprise/tenants/acme/evidence"
  echo GLOBAL > "$T/ws/docs/rules/domain/autonomous-safety.md"
  echo ACME > "$T/ws/.claude/enterprise/tenants/acme/evidence/acme.md"
  "$T/ws/scripts/enterprise/compliance-evidence-collector.sh" --framework dora --date 2026-01-01 >/dev/null
  "$T/ws/scripts/enterprise/compliance-evidence-collector.sh" --framework dora --tenant acme --date 2026-01-02 >/dev/null
  run "$T/ws/scripts/enterprise/compliance-report-generator.sh" --framework dora --tenant acme
  [ "$status" -eq 0 ]
  [[ "$output" == *"acme.md"* ]]
  [[ "$output" != *"autonomous-safety.md"* ]]
  run "$T/ws/scripts/enterprise/compliance-report-generator.sh" --framework dora
  [[ "$output" == *"autonomous-safety.md"* ]]
  [[ "$output" != *"acme.md"* ]]
}

@test "informe: slug de tenant inválido se rechaza" {
  run "$R/scripts/enterprise/compliance-report-generator.sh" --framework dora --tenant '../x'
  [ "$status" -ne 0 ]
}

# ── Ronda 4: privilegios mínimos por rol ─────────────────────────────────────

@test "pg: el purger concedido a un rol con GRANT ALL no abre UPDATE ni INSERT, y la purga sigue" {
  pg_start; mk_ws
  psql "$PGC dbname=postgres" -qAt -c "GRANT savia_audit_purger TO app" >/dev/null
  run psql "$PGC dbname=savia user=app" -qAt -v ON_ERROR_STOP=1 -c "UPDATE audit_log SET operation='DELETE'"
  # RLS sin política UPDATE filtra en silencio (0 filas, sin error): se comprueba el efecto abajo.
  run psql "$PGC dbname=savia user=app" -qAt -v ON_ERROR_STOP=1 -c "INSERT INTO audit_log(table_name,record_id,operation) VALUES ('x','1','INSERT')"
  [ "$status" -ne 0 ]
  ops="$(psql "$PGC dbname=savia" -qAt -c "SELECT DISTINCT operation FROM audit_log")"
  [ "$ops" = "INSERT" ]
  run env PGDATABASE="$PGC dbname=savia user=own" "$T/ws/scripts/enterprise/audit-purge.sh" --before 2999-01-01 --table tenants --confirm
  [ "$status" -eq 0 ]
  [ "$(psql "$PGC dbname=savia" -qAt -c "SELECT count(*) FROM audit_log")" -eq 0 ]
}

@test "pg: audit-search falla con mensaje claro si el rol no es miembro de savia_audit_reader" {
  pg_start; mk_ws
  run env SAVIA_ENTERPRISE_DSN="$PGC dbname=savia user=own" "$T/ws/scripts/enterprise/audit-search.sh" --since 30d --tenant 123e4567-e89b-12d3-a456-426614174000
  [ "$status" -ne 0 ]
  [[ "$output" == *"savia_audit_reader"* ]]
  [[ "$output" != *"(0 rows)"* ]]
}
