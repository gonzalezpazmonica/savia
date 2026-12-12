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
  [[ -n "${EXT_ROOT:-}" ]] && rm -rf "$EXT_ROOT" 2>/dev/null || true
  unset SAVIA_TENANT CLAUDE_PROJECT_DIR FAKE_ROOT EXT_ROOT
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

# --- r1: tenants en almacenamiento externo y fail-closed del resolvedor ---

ext_dir() {
  EXT_ROOT=$(mktemp -d "$TMPBASE/ext.XXXXXX")
  export EXT_ROOT
}

# PATH mínimo con jq y sin python3.
minimal_path() {
  local bindir="$FAKE_ROOT/nobin2" c p
  mkdir -p "$bindir"
  for c in bash cat sed head grep date mkdir dirname jq timeout env tr awk cut basename readlink realpath wc sort; do
    p=$(command -v "$c" 2>/dev/null) && [[ -n "$p" && "$p" == /* ]] && ln -sf "$p" "$bindir/$c"
  done
  printf '%s' "$bindir"
}

run_with_path() {
  run env PATH="$1" "$(command -v bash)" -c \
    "printf '%s' '{\"tool_input\":{\"file_path\":\"tenants/alpha/real-dir/f.txt\"}}' | bash '$FAKE_ROOT/.claude/enterprise/hooks/tenant-isolation-gate.sh'"
}

@test "r1 P1-1 S1: tenants/beta es enlace a un directorio externo, leerlo se bloquea" {
  ext_dir
  mkdir -p "$EXT_ROOT/beta"; printf 'x\n' > "$EXT_ROOT/beta/secret.txt"
  rm -rf "$FAKE_ROOT/tenants/beta"
  ln -s "$EXT_ROOT/beta" "$FAKE_ROOT/tenants/beta"
  run gate '{"tool_input":{"file_path":"tenants/beta/secret.txt"}}'
  [ "$status" -eq 2 ]
}

@test "r1 P1-1 S2: tenants es enlace a un directorio externo, leer otro tenant se bloquea" {
  ext_dir
  mkdir -p "$EXT_ROOT/alpha" "$EXT_ROOT/beta"; printf 'x\n' > "$EXT_ROOT/beta/secret.txt"
  rm -rf "$FAKE_ROOT/tenants"
  ln -s "$EXT_ROOT" "$FAKE_ROOT/tenants"
  run gate '{"tool_input":{"file_path":"tenants/beta/secret.txt"}}'
  [ "$status" -eq 2 ]
}

@test "r1 P1-1: ruta absoluta al destino externo de otro tenant se bloquea" {
  ext_dir
  mkdir -p "$EXT_ROOT/beta"; printf 'x\n' > "$EXT_ROOT/beta/secret.txt"
  rm -rf "$FAKE_ROOT/tenants/beta"
  ln -s "$EXT_ROOT/beta" "$FAKE_ROOT/tenants/beta"
  run gate "{\"tool_input\":{\"file_path\":\"$FAKE_ROOT/tenants/beta/secret.txt\"}}"
  [ "$status" -eq 2 ]
}

@test "r1 P1-1: atajo fuera de tenants hacia el destino externo de beta se bloquea" {
  ext_dir
  mkdir -p "$EXT_ROOT/beta"; printf 'x\n' > "$EXT_ROOT/beta/secret.txt"
  rm -rf "$FAKE_ROOT/tenants/beta"
  ln -s "$EXT_ROOT/beta" "$FAKE_ROOT/tenants/beta"
  ln -s "$EXT_ROOT/beta" "$FAKE_ROOT/atajo"
  run gate '{"tool_input":{"file_path":"atajo/secret.txt"}}'
  [ "$status" -eq 2 ]
}

@test "r1 P1-2 S3: enlace alpha/ext a un directorio externo al workspace se bloquea" {
  ext_dir
  ln -s "$EXT_ROOT" "$FAKE_ROOT/tenants/alpha/ext"
  run gate '{"tool_input":{"file_path":"tenants/alpha/ext/x"}}'
  [ "$status" -eq 2 ]
}

@test "r1 P1-2: acceso directo a una ruta externa fuera del tenant sigue permitido" {
  run gate '{"tool_input":{"file_path":"/etc/hostname"}}'
  [ "$status" -eq 0 ]
}

@test "r1: tenant activo almacenado fuera del workspace (alpha es enlace) se permite" {
  ext_dir
  mkdir -p "$EXT_ROOT/alpha-data"
  rm -rf "$FAKE_ROOT/tenants/alpha"
  ln -s "$EXT_ROOT/alpha-data" "$FAKE_ROOT/tenants/alpha"
  run gate '{"tool_input":{"file_path":"tenants/alpha/f.txt"}}'
  [ "$status" -eq 0 ]
}

@test "r1 P2-1: python3 ausente con tenant activo se bloquea" {
  local bindir; bindir=$(minimal_path)
  [ ! -e "$bindir/python3" ]
  run_with_path "$bindir"
  [ "$status" -eq 2 ]
}

@test "r1 P2-1: python3 que falla al resolver se bloquea" {
  local bindir; bindir=$(minimal_path)
  printf '#!/bin/sh\nexit 1\n' > "$bindir/python3"; chmod +x "$bindir/python3"
  run_with_path "$bindir"
  [ "$status" -eq 2 ]
}

@test "r1 P2-1: resolución vacía se bloquea" {
  local bindir; bindir=$(minimal_path)
  printf '#!/bin/sh\nexit 0\n' > "$bindir/python3"; chmod +x "$bindir/python3"
  run_with_path "$bindir"
  [ "$status" -eq 2 ]
}

@test "r2 P1-1 S7: salto de línea en la ruta no falsifica la salida del resolvedor" {
  run gate '{"tool_input":{"file_path":"tenants/beta/x\n0\n\n1"}}'
  [ "$status" -eq 2 ]
}

@test "r2 P1-1: carácter de control en la ruta con tenant activo se bloquea" {
  run gate '{"tool_input":{"file_path":"tenants/alpha/real-dir/a\tb"}}'
  [ "$status" -eq 2 ]
}

@test "r2 P1-1: control sin salto de línea sigue bloqueando cross-tenant" {
  run gate '{"tool_input":{"file_path":"tenants/beta/x01"}}'
  [ "$status" -eq 2 ]
}

@test "r2 P2-1 S6: enlace seguido de .. no se colapsa por texto" {
  mkdir -p "$FAKE_ROOT/tenants/beta/sub"
  ln -s ../beta/sub "$FAKE_ROOT/tenants/alpha/l"
  run gate '{"tool_input":{"file_path":"tenants/alpha/l/../secret.txt"}}'
  [ "$status" -eq 2 ]
}

@test "r3 P1-1 S8: salto de línea en el destino del enlace no falsifica la salida del resolvedor" {
  mkdir -p "$FAKE_ROOT/tenants/beta"
  printf 'top-secret\n' > "$FAKE_ROOT/tenants/beta/$(printf 'x\n0\n\n1')"
  ln -s "../beta/$(printf 'x\n0\n\n1')" "$FAKE_ROOT/tenants/alpha/link"
  run gate '{"tool_input":{"file_path":"tenants/alpha/link"}}'
  [ "$status" -eq 2 ]
}

@test "r3 P1-1 S8b: el mismo enlace con destino de nombre normal sigue bloqueado" {
  ln -s ../beta/secret.txt "$FAKE_ROOT/tenants/alpha/l2"
  run gate '{"tool_input":{"file_path":"tenants/alpha/l2"}}'
  [ "$status" -eq 2 ]
}

@test "r3 P1-1 S8c: la auditoría no registra un destino falsificado como own-tenant" {
  printf 'top-secret\n' > "$FAKE_ROOT/tenants/beta/$(printf 'x\n0\n\n1')"
  ln -s "../beta/$(printf 'x\n0\n\n1')" "$FAKE_ROOT/tenants/alpha/link"
  run gate '{"tool_input":{"file_path":"tenants/alpha/link"}}'
  ! grep -q '"verdict":"ALLOW"' "$FAKE_ROOT/output/tenant-audit.jsonl"
}

@test "r3 P1-1: destino de enlace con nombre legítimo dentro de alpha se permite" {
  printf 'ok\n' > "$FAKE_ROOT/tenants/alpha/real-dir/dato.txt"
  ln -s real-dir/dato.txt "$FAKE_ROOT/tenants/alpha/ok"
  run gate '{"tool_input":{"file_path":"tenants/alpha/ok"}}'
  [ "$status" -eq 0 ]
}

@test "r2 P2-1: .. sin enlaces dentro del tenant activo se sigue permitiendo" {
  run gate '{"tool_input":{"file_path":"tenants/alpha/real-dir/../f.txt"}}'
  [ "$status" -eq 0 ]
}
