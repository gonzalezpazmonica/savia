#!/usr/bin/env bats
# BATS tests: tenant-isolation-gate.sh — enlaces simbólicos y entrada inválida
# SCRIPT=.claude/enterprise/hooks/tenant-isolation-gate.sh
# TARGET=.claude/enterprise/hooks/tenant-isolation-gate.sh
# SPEC: SPEC-SE-002 Multi-Tenant & RBAC
# Auditoría externa de Codex (RBAC y multi-inquilino), P1 enlace entre tenants y P2 fail-open.
# Criterio: la ruta se resuelve (realpath) y se autoriza por la raíz canónica del
# tenant activo; entrada inválida o resolución fallida con módulo y tenant activos → exit 2.

GATE=".claude/enterprise/hooks/tenant-isolation-gate.sh"
RESOLVER=".claude/enterprise/hooks/tenant-resolver.sh"
# Directorio temporal: SAVIA_TEST_TMPDIR si existe (uso local), si no el de bats.
TMPBASE="${SAVIA_TEST_TMPDIR:-${BATS_TEST_TMPDIR:-${BATS_TMPDIR:-${TMPDIR:-/tmp}}}}"

setup() {
  mkdir -p "$TMPBASE"
  FAKE_ROOT=$(mktemp -d "$TMPBASE/ws.XXXXXX")
  export FAKE_ROOT
  mkdir -p "$FAKE_ROOT/.claude/enterprise/hooks" \
           "$FAKE_ROOT/tenants/alpha/real-dir" \
           "$FAKE_ROOT/tenants/beta" \
           "$FAKE_ROOT/output"
  cp "$GATE" "$RESOLVER" "$FAKE_ROOT/.claude/enterprise/hooks/"
  chmod +x "$FAKE_ROOT/.claude/enterprise/hooks/"*.sh
  printf 'top-secret\n' > "$FAKE_ROOT/tenants/beta/secret.txt"
  printf '{"modules":{"multi-tenant":{"enabled":true}}}\n' \
    > "$FAKE_ROOT/.claude/enterprise/manifest.json"
  export CLAUDE_PROJECT_DIR="$FAKE_ROOT"
  export SAVIA_TENANT=alpha
}

teardown() {
  rm -rf "$FAKE_ROOT" 2>/dev/null || true
  unset SAVIA_TENANT CLAUDE_PROJECT_DIR FAKE_ROOT
}

gate() {
  printf '%s' "$1" | bash "$FAKE_ROOT/.claude/enterprise/hooks/tenant-isolation-gate.sh"
}

@test "P1: enlace alpha/link -> ../beta queda bloqueado (relativa)" {
  ln -s ../beta "$FAKE_ROOT/tenants/alpha/link"
  run gate '{"tool_input":{"file_path":"tenants/alpha/link/secret.txt"}}'
  [ "$status" -eq 2 ]
}

@test "P1: enlace alpha/link -> beta queda bloqueado (absoluta)" {
  ln -s ../beta "$FAKE_ROOT/tenants/alpha/link"
  run gate "{\"tool_input\":{\"file_path\":\"$FAKE_ROOT/tenants/alpha/link/secret.txt\"}}"
  [ "$status" -eq 2 ]
}

@test "P1: fichero nuevo bajo el enlace a beta queda bloqueado" {
  ln -s ../beta "$FAKE_ROOT/tenants/alpha/link"
  run gate '{"tool_input":{"file_path":"tenants/alpha/link/nuevo/aun-no-existe.txt"}}'
  [ "$status" -eq 2 ]
}

@test "P1: enlace alpha/out -> directorio fuera de tenants queda bloqueado" {
  mkdir -p "$FAKE_ROOT/otro"
  ln -s ../../otro "$FAKE_ROOT/tenants/alpha/out"
  run gate '{"tool_input":{"file_path":"tenants/alpha/out/x.txt"}}'
  [ "$status" -eq 2 ]
}

@test "P1: enlace fuera de tenants que apunta a beta queda bloqueado" {
  ln -s tenants/beta "$FAKE_ROOT/atajo"
  run gate '{"tool_input":{"file_path":"atajo/secret.txt"}}'
  [ "$status" -eq 2 ]
}

@test "P1: enlace a un directorio dentro de alpha se permite" {
  ln -s real-dir "$FAKE_ROOT/tenants/alpha/ok-link"
  run gate '{"tool_input":{"file_path":"tenants/alpha/ok-link/f.txt"}}'
  [ "$status" -eq 0 ]
}

@test "P1: fichero nuevo en alpha se permite" {
  run gate '{"tool_input":{"file_path":"tenants/alpha/real-dir/nuevo/aun-no-existe.txt"}}'
  [ "$status" -eq 0 ]
}

@test "P1: acceso directo cross-tenant sigue bloqueado" {
  run gate '{"tool_input":{"file_path":"tenants/beta/secret.txt"}}'
  [ "$status" -eq 2 ]
}

@test "P2-2: docs/ dentro de otro tenant no la salva la allowlist" {
  run gate '{"tool_input":{"file_path":"tenants/beta/docs/secret.md"}}'
  [ "$status" -eq 2 ]
}

@test "P2-2: scripts/ y tests/ dentro de otro tenant (absoluta) bloqueados" {
  run gate "{\"tool_input\":{\"file_path\":\"$FAKE_ROOT/tenants/beta/scripts/x.sh\"}}"
  [ "$status" -eq 2 ]
  run gate "{\"tool_input\":{\"file_path\":\"$FAKE_ROOT/tenants/beta/tests/x.bats\"}}"
  [ "$status" -eq 2 ]
}

@test "P2-2: docs/ de la raíz del workspace sigue permitido" {
  run gate '{"tool_input":{"file_path":"docs/readme.md"}}'
  [ "$status" -eq 0 ]
}

@test "P2: JSON roto con tenant activo se bloquea" {
  run gate '{no es json'
  [ "$status" -eq 2 ]
}

@test "P2: stdin vacío con tenant activo se bloquea" {
  run gate ''
  [ "$status" -eq 2 ]
}

@test "P2: JSON sin ruta con tenant activo se bloquea" {
  run gate '{"tool_input":{}}'
  [ "$status" -eq 2 ]
}

@test "P2: jq ausente con tenant activo se bloquea" {
  local bindir="$FAKE_ROOT/nobin"
  mkdir -p "$bindir"
  local c p
  for c in bash cat sed head grep date mkdir dirname python3 timeout env tr awk cut basename readlink realpath wc sort; do
    p=$(command -v "$c" 2>/dev/null) && [[ -n "$p" && "$p" == /* ]] && ln -sf "$p" "$bindir/$c"
  done
  [ ! -e "$bindir/jq" ]
  run env PATH="$bindir" "$(command -v bash)" -c \
    "printf '%s' '{\"tool_input\":{\"file_path\":\"tenants/alpha/real-dir/f.txt\"}}' | bash '$FAKE_ROOT/.claude/enterprise/hooks/tenant-isolation-gate.sh'"
  [ "$status" -eq 2 ]
}

@test "P2: módulo deshabilitado y JSON roto no cambia (exit 0)" {
  printf '{"modules":{"multi-tenant":{"enabled":false}}}\n' \
    > "$FAKE_ROOT/.claude/enterprise/manifest.json"
  run gate '{no es json'
  [ "$status" -eq 0 ]
}

@test "P2: sin tenant activo y JSON roto no cambia (exit 0)" {
  unset SAVIA_TENANT
  run gate '{no es json'
  [ "$status" -eq 0 ]
}
