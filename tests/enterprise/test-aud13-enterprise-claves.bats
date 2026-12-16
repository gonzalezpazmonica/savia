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
  grep -q "LIMIT 10" "$PSQL_LOG"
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
