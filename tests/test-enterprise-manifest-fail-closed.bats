#!/usr/bin/env bats
# tests/test-enterprise-manifest-fail-closed.bats
# Auditoría Codex lib/enterprise-helpers: un manifiesto ilegible o con JSON
# inválido no puede equivaler a «módulo deshabilitado» (fail-open del guard de
# egress). Tres estados: ausente/desactivado => 1 (el hook no bloquea);
# ilegible => 2 + stderr (el hook bloquea).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d "${TMPDIR:-/tmp}/ent-fc.XXXXXX")"
  export CLAUDE_PROJECT_DIR="$T"
  mkdir -p "$T/.claude/enterprise" "$T/tenants/acme"
  printf 'mode: sovereign\nnetwork:\n  allowed_hosts: []\n' > "$T/tenants/acme/deployment.yaml"
  export SAVIA_TENANT=acme
  GUARD="$REPO_ROOT/.claude/enterprise/hooks/network-egress-guard.sh"
  INPUT='{"tool_input":{"command":"curl https://example.invalid"}}'
}

teardown() {
  [[ -n "${T:-}" && -d "$T" ]] && rm -rf "$T"
}

_guard() {
  printf '%s' "$INPUT" | bash "$GUARD"
}

@test "enterprise_enabled: manifiesto con JSON roto devuelve 2 y avisa por stderr" {
  echo '{broken' > "$T/.claude/enterprise/manifest.json"
  run bash -c 'source "$1/scripts/lib/enterprise-helpers.sh"; enterprise_enabled sovereign-deployment' _ "$REPO_ROOT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"manifest"* ]]
}

@test "enterprise_enabled: manifiesto que no es un objeto devuelve 2" {
  echo '[1,2]' > "$T/.claude/enterprise/manifest.json"
  run bash -c 'source "$1/scripts/lib/enterprise-helpers.sh"; enterprise_enabled sovereign-deployment' _ "$REPO_ROOT"
  [ "$status" -eq 2 ]
}

@test "enterprise_enabled: manifiesto ausente devuelve 1 (sin cambio)" {
  run bash -c 'source "$1/scripts/lib/enterprise-helpers.sh"; enterprise_enabled sovereign-deployment' _ "$REPO_ROOT"
  [ "$status" -eq 1 ]
}

@test "enterprise_enabled: módulo desactivado devuelve 1 y activado 0" {
  echo '{"modules":{"sovereign-deployment":{"enabled":false}}}' > "$T/.claude/enterprise/manifest.json"
  run bash -c 'source "$1/scripts/lib/enterprise-helpers.sh"; enterprise_enabled sovereign-deployment' _ "$REPO_ROOT"
  [ "$status" -eq 1 ]
  echo '{"modules":{"sovereign-deployment":{"enabled":true}}}' > "$T/.claude/enterprise/manifest.json"
  run bash -c 'source "$1/scripts/lib/enterprise-helpers.sh"; enterprise_enabled sovereign-deployment' _ "$REPO_ROOT"
  [ "$status" -eq 0 ]
}

@test "egress guard: manifiesto roto en modo sovereign bloquea el curl" {
  echo '{broken' > "$T/.claude/enterprise/manifest.json"
  run _guard
  [ "$status" -eq 2 ]
  [[ "$output" == *"BLOCKED"* ]]
}

@test "egress guard: sin manifiesto no bloquea (no regresión)" {
  run _guard
  [ "$status" -eq 0 ]
}

@test "egress guard: módulo desactivado no bloquea (no regresión)" {
  echo '{"modules":{"sovereign-deployment":{"enabled":false}}}' > "$T/.claude/enterprise/manifest.json"
  run _guard
  [ "$status" -eq 0 ]
}

@test "egress guard: módulo activo y sovereign sigue bloqueando (no regresión)" {
  echo '{"modules":{"sovereign-deployment":{"enabled":true}}}' > "$T/.claude/enterprise/manifest.json"
  run _guard
  [ "$status" -eq 2 ]
}
