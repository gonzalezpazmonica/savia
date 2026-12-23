#!/usr/bin/env bats
# Auditoría independiente Codex 2026-12-16 (aud13): audit-search, audit-trigger, colector.

setup() {
  T="$(mktemp -d)"
  R="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  mkdir -p "$T/bin"
  # psql simulado: registra el SQL recibido y no toca nada.
  cat > "$T/bin/psql" <<'PSQL'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$PSQL_LOG"
PSQL
  chmod +x "$T/bin/psql"
  export PSQL_LOG="$T/psql.log" PATH="$T/bin:$PATH" SAVIA_ENTERPRISE_DSN="postgres://x/y"
}
teardown() { rm -rf "$T"; }

@test "audit-search rechaza --limit con SQL inyectado y no llama a psql" {
  run "$R/scripts/enterprise/audit-search.sh" --since 2000-01-01 --limit '1; DELETE FROM audit_log; --'
  [ "$status" -eq 2 ]
  [ ! -s "$PSQL_LOG" ]
}

@test "audit-search rechaza --since con SQL inyectado y no llama a psql" {
  run "$R/scripts/enterprise/audit-search.sh" --since "2000-01-01'::timestamptz; DELETE FROM audit_log; --"
  [ "$status" -eq 2 ]
  [ ! -s "$PSQL_LOG" ]
}

@test "audit-search acepta filtros válidos" {
  run "$R/scripts/enterprise/audit-search.sh" --since 30d --limit 10 --tenant 123e4567-e89b-12d3-a456-426614174000
  [ "$status" -eq 0 ]
  grep -q "limit_n=10" "$PSQL_LOG"
}

@test "audit-trigger.sql redacta claves sensibles antes de copiar filas al rastro" {
  grep -q "audit_redact" "$R/scripts/enterprise/audit-trigger.sql"
  ! grep -E "THEN NULL ELSE to_jsonb\((OLD|NEW)\) END" "$R/scripts/enterprise/audit-trigger.sql"
}

@test "colector: cp fallido no se marca collected:true y el proceso falla" {
  mkdir -p "$T/ws/scripts/enterprise" "$T/ws/docs/rules/domain"
  cp "$R/scripts/enterprise/compliance-evidence-collector.sh" "$T/ws/scripts/enterprise/"
  echo x > "$T/ws/docs/rules/domain/autonomous-safety.md"
  # cp que siempre falla
  printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/cp"; chmod +x "$T/bin/cp"
  run "$T/ws/scripts/enterprise/compliance-evidence-collector.sh" --framework dora --date 2026-01-01
  [ "$status" -ne 0 ]
  ! grep -q '"collected":true' "$T/ws/output/compliance-evidence/2026-01-01/index.json"
}

# ── Ronda 2 (revisión Codex HOLD): redacción, acceso al rastro, tenant ──────
# Nota: no hay Postgres en CI local; los tests de SQL son estructurales.

@test "audit_redact: coincidencia por subcadena y recursiva, la GUC solo amplía" {
  f="$R/scripts/enterprise/audit-trigger.sql"
  grep -q "lower(v_key) ~ v_pattern" "$f"
  grep -q "jsonb_typeof(v_val) IN ('object', 'array')" "$f"
  grep -q "jsonb_array_elements" "$f"
  ! grep -q "ARRAY\['password'" "$f"
  # IMMUTABLE sería incorrecto: lee current_setting
  ! grep -A2 "FUNCTION audit_redact" "$f" | grep -q IMMUTABLE
  # la política cubre claves reales de api_keys/tenants
  for k in api_key password_hash client_secret refresh_token authorization cookie; do
    grep -Eo "v_pattern text +:= '[^']*'" "$f" | python3 -c "
import re,sys
pat=sys.stdin.read().split(\"'\")[1]
assert re.search(pat,'$k'), '$k'"
  done
}

@test "audit_log: acceso restringido, lectura por rol y RLS forzada, inserción solo por trigger definer" {
  f="$R/scripts/enterprise/audit-trigger.sql"
  grep -q "REVOKE ALL ON audit_log FROM PUBLIC" "$f"
  grep -q "GRANT SELECT ON audit_log TO savia_audit_reader" "$f"
  grep -q "FORCE ROW LEVEL SECURITY" "$f"
  grep -q "FOR SELECT TO savia_audit_reader" "$f"
  grep -q "SECURITY DEFINER SET search_path" "$f"
  grep -q "REVOKE ALL ON FUNCTION audit_trigger_fn() FROM PUBLIC" "$f"
}

@test "colector: tenant concreto no copia fuentes globales" {
  mkdir -p "$T/ws/scripts/enterprise" "$T/ws/docs/rules/domain" "$T/ws/.claude/enterprise/tenants/acme/evidence"
  cp "$R/scripts/enterprise/compliance-evidence-collector.sh" "$T/ws/scripts/enterprise/"
  echo GLOBAL > "$T/ws/docs/rules/domain/autonomous-safety.md"
  echo ACME > "$T/ws/.claude/enterprise/tenants/acme/evidence/acme.md"
  run "$T/ws/scripts/enterprise/compliance-evidence-collector.sh" --framework dora --tenant acme --date 2026-01-01
  [ "$status" -eq 0 ]
  b="$T/ws/output/compliance-evidence/acme/2026-01-01/dora/evidence-bundle"
  [ -f "$b/acme.md" ]
  [ ! -e "$b/autonomous-safety.md" ]
  ! grep -rq GLOBAL "$T/ws/output"
}

@test "colector: slug de tenant inválido (path traversal) se rechaza" {
  mkdir -p "$T/ws/scripts/enterprise"
  cp "$R/scripts/enterprise/compliance-evidence-collector.sh" "$T/ws/scripts/enterprise/"
  run "$T/ws/scripts/enterprise/compliance-evidence-collector.sh" --tenant '../x' --date 2026-01-01
  [ "$status" -ne 0 ]
  [ ! -e "$T/ws/output" ]
}
