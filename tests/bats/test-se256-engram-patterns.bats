#!/usr/bin/env bats
# tests/bats/test-se256-engram-patterns.bats — SE-256
# Ref: SE-256 Engram Patterns (S1 y S2 archivados; queda S3)
set -uo pipefail

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  VERIFY_PRINCIPAL="$REPO_ROOT/scripts/verify-principal.sh"
  TMPS=()
}

teardown() {
  local d
  for d in "${TMPS[@]:-}"; do
    if [[ -n "$d" ]]; then rm -rf "$d"; fi
  done
  return 0
}

# ── Slice 3: Principal verification ────────────────────────────────────

@test "AC-3.1: verify-principal existe y es ejecutable" {
  [ -f "$VERIFY_PRINCIPAL" ]
  [ -x "$VERIFY_PRINCIPAL" ]
}

@test "AC-3.2: verify-principal verifica un principal autenticado (código 0 y señal)" {
  local t; t="$(mktemp -d)"; TMPS+=("$t")
  mkdir -p "$t/tree/scripts" "$t/tree/.claude" "$t/home/.savia/sessions"
  cp "$VERIFY_PRINCIPAL" "$t/tree/scripts/"
  echo operadora > "$t/home/.savia/principal"
  date -u > "$t/home/.savia/sessions/s1.session"
  echo '{"session_id":"s1"}' > "$t/tree/.claude/settings.local.json"
  HOME="$t/home" run bash "$t/tree/scripts/verify-principal.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Principal verificado: operadora"* ]]
  [[ "$output" == *"ART-16"* ]]
}

@test "AC-3.2b: principal no autenticado (sesion no registrada) falla aunque imprima ART-16" {
  local t; t="$(mktemp -d)"; TMPS+=("$t")
  mkdir -p "$t/tree/scripts" "$t/tree/.claude" "$t/home/.savia"
  cp "$VERIFY_PRINCIPAL" "$t/tree/scripts/"
  echo operadora > "$t/home/.savia/principal"
  echo '{"session_id":"s1"}' > "$t/tree/.claude/settings.local.json"
  HOME="$t/home" run bash "$t/tree/scripts/verify-principal.sh"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Principal verificado"* ]]
}

@test "AC-3.3: verify-principal rechaza sin principal registrado" {
  local t; t="$(mktemp -d)"; TMPS+=("$t")
  HOME="$t" run bash "$VERIFY_PRINCIPAL"
  [ "$status" -ne 0 ]
}

@test "AC-3.4: verify-principal rejects null principal path" {
  run env PRINCIPAL_FILE="" bash "$VERIFY_PRINCIPAL"
  [ "$status" -ne 0 ]
}

@test "AC-3.5: verify-principal handles missing file without timeout" {
  run timeout 5 bash "$VERIFY_PRINCIPAL" /nonexistent/principal
  [ "$status" -ne 0 ]
}
