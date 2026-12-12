#!/usr/bin/env bash
# tenant-isolation-gate.sh — Cross-tenant access prevention hook
# SPEC: SPEC-SE-002 Multi-Tenant & RBAC
# Layer: Enterprise (PreToolUse: Edit|Write|Read)
#
# Blocks any attempt to read/write a path under tenants/<other-slug>/
# when the active tenant is X. The path is RESOLVED (symlinks followed) and
# authorised by its canonical location, not by its text. Allows:
#   - Own tenant paths (tenants/<active>/...) that resolve inside the tenant
#   - Core dirs of the workspace root (.claude/, scripts/, docs/, tests/, output/)
# No-op when multi-tenant module is disabled or no tenant is active.
# Fail-closed: with module and tenant active, invalid input (empty stdin,
# broken JSON, no path, jq/python3 missing, failed resolution) → exit 2.
#
# Audit log: output/tenant-audit.jsonl (append-only)

set -uo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
MANIFEST="$PROJECT_DIR/.claude/enterprise/manifest.json"
AUDIT_LOG="$PROJECT_DIR/output/tenant-audit.jsonl"
RESOLVER="$PROJECT_DIR/.claude/enterprise/hooks/tenant-resolver.sh"

# Gate: only run if Enterprise multi-tenant module is enabled
if [[ ! -f "$MANIFEST" ]]; then
  exit 0
fi

if command -v jq >/dev/null 2>&1; then
  ENABLED=$(jq -r '.modules["multi-tenant"].enabled // false' "$MANIFEST" 2>/dev/null)
else
  ENABLED=$(grep -A2 '"multi-tenant"' "$MANIFEST" 2>/dev/null | grep '"enabled"' | grep -o 'true\|false' | head -1)
fi
[[ "$ENABLED" != "true" ]] && exit 0

# Resolve active tenant
if [[ -f "$RESOLVER" ]]; then
  # shellcheck source=/dev/null
  source "$RESOLVER"
  ACTIVE_TENANT=$(tenant_resolve)
else
  ACTIVE_TENANT="${SAVIA_TENANT:-}"
fi

# No active tenant → no-op (single-tenant mode)
[[ -z "$ACTIVE_TENANT" ]] && exit 0

# Read stdin JSON
INPUT=""
if [[ ! -t 0 ]]; then
  if command -v timeout >/dev/null 2>&1 && timeout --version >/dev/null 2>&1; then
    INPUT=$(timeout 3 cat 2>/dev/null) || true
  else
    INPUT=$(cat 2>/dev/null) || true
  fi
fi

NORM_PATH="(sin ruta)"

log_decision() {
  local verdict="$1" reason="$2"
  mkdir -p "$(dirname "$AUDIT_LOG")" 2>/dev/null
  local ts safe
  ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null)
  safe="${NORM_PATH//[$'\n\r"\\']/ }"
  printf '{"ts":"%s","tenant_id":"%s","path":"%s","verdict":"%s","reason":"%s"}\n' \
    "$ts" "$ACTIVE_TENANT" "$safe" "$verdict" "$reason" >> "$AUDIT_LOG" 2>/dev/null || true
}

fail_closed() {
  log_decision "BLOCK" "$1"
  echo "BLOQUEADO [tenant-isolation]: $1 (fail-closed, tenant activo: $ACTIVE_TENANT)" >&2
  exit 2
}

[[ -z "$INPUT" ]] && fail_closed "entrada vacia"
command -v jq >/dev/null 2>&1 || fail_closed "jq no disponible"
command -v python3 >/dev/null 2>&1 || fail_closed "python3 no disponible"

FILE_PATH=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // .tool_input.path // empty' 2>/dev/null) \
  || fail_closed "JSON invalido"
[[ -z "$FILE_PATH" ]] && fail_closed "sin ruta en la entrada"
# Defensa en profundidad: una ruta con caracteres de control (saltos de linea,
# tabuladores...) nunca es legitima. El protocolo del resolvedor ya no depende de
# esto (sale como JSON), pero se bloquea a proposito: fail-closed, sin falsos
# positivos reales.
[[ "$FILE_PATH" == *[[:cntrl:]]* ]] && fail_closed "caracter de control en la ruta"

# Resolve the path: follow the symlinks of the existing prefix (realpath is
# non-strict, so new files work) and compare with the canonical workspace root.
# Output: ONE JSON object (json.dumps escapes every control character, so a link
# target with newlines cannot forge another field):
#   kind     in = resolved inside the workspace root, out = outside
#   path     relative to the root when "in", absolute when "out"
#   escape   1 when the lexical path is inside the active tenant but resolves
#            outside realpath(tenants/<active>) (inside or outside the workspace)
#   cross    slug of ANOTHER tenant when the lexical or the resolved path belongs
#            to it (also when that tenant dir, or tenants/, is a link elsewhere)
#   own      1 when the lexical path is in the active tenant and does not escape
RESOLVED=$(python3 - "$PROJECT_DIR" "$FILE_PATH" "$ACTIVE_TENANT" <<'PY' 2>/dev/null
import json, os, sys
project, raw, active = sys.argv[1], sys.argv[2].replace("\\", "/"), sys.argv[3]
root = os.path.realpath(project)
joined = raw if os.path.isabs(raw) else os.path.join(project, raw)
lexical = os.path.normpath(joined)
# Sin normpath previo: normpath colapsa "enlace/.." por texto, el nucleo no.
resolved = os.path.realpath(joined)
def under(p, base):
    return p == base or p.startswith(base.rstrip("/") + "/")
def slug_of(p, bases):
    for b in bases:
        if p != b and under(p, b):
            return os.path.relpath(p, b).split(os.sep)[0]
    return ""
lex_tenants = {os.path.join(os.path.normpath(project), "tenants"), os.path.join(root, "tenants")}
tenants_real = os.path.realpath(os.path.join(root, "tenants"))
active_root = os.path.realpath(os.path.join(root, "tenants", active))
lex_slug = slug_of(lexical, lex_tenants)
res_slug = slug_of(resolved, {tenants_real, os.path.join(root, "tenants")})
if not res_slug and os.path.isdir(tenants_real):
    for name in sorted(os.listdir(tenants_real)):
        if name != active and under(resolved, os.path.realpath(os.path.join(tenants_real, name))):
            res_slug = name
            break
cross = lex_slug if lex_slug and lex_slug != active else (res_slug if res_slug != active else "")
escape = int(lex_slug == active and not under(resolved, active_root))
own = int(lex_slug == active and not escape)
if under(resolved, root):
    kind, rel = "in", os.path.relpath(resolved, root)
else:
    kind, rel = "out", resolved
print(json.dumps({"kind": kind, "path": rel, "escape": escape, "cross": cross, "own": own}))
PY
) || fail_closed "no se pudo resolver la ruta"
# jq -e falla si la salida no es un unico objeto JSON valido; las cadenas salen
# escapadas, asi que un caracter de control en la ruta resuelta no parte campos.
KIND=$(printf '%s' "$RESOLVED" | jq -er '.kind' 2>/dev/null) || fail_closed "no se pudo resolver la ruta"
NORM_PATH=$(printf '%s' "$RESOLVED" | jq -er '.path' 2>/dev/null) || fail_closed "no se pudo resolver la ruta"
ESCAPE=$(printf '%s' "$RESOLVED" | jq -er '.escape' 2>/dev/null) || fail_closed "no se pudo resolver la ruta"
CROSS=$(printf '%s' "$RESOLVED" | jq -er '.cross' 2>/dev/null) || fail_closed "no se pudo resolver la ruta"
OWN=$(printf '%s' "$RESOLVED" | jq -er '.own' 2>/dev/null) || fail_closed "no se pudo resolver la ruta"
[[ -z "$KIND" || -z "$NORM_PATH" ]] && fail_closed "no se pudo resolver la ruta"

block_cross() {
  log_decision "BLOCK" "$1"
  echo "BLOQUEADO [tenant-isolation]: acceso cross-tenant denegado" >&2
  echo "  Active tenant:  $ACTIVE_TENANT" >&2
  echo "  Target tenant:  ${2:-?}" >&2
  echo "  Path:           $NORM_PATH" >&2
  exit 2
}

# Lexically inside the active tenant but the resolution leaves it (symlink out)
[[ "$ESCAPE" == "1" ]] && block_cross "symlink-escape" "(fuera del tenant activo)"

# Another tenant by its lexical name or by its real location (also when its dir,
# or tenants/ itself, is a link to storage outside the workspace)
[[ -n "$CROSS" ]] && block_cross "cross-tenant" "$CROSS"

# Lexically in the active tenant and resolving inside it (maybe external storage)
if [[ "$OWN" == "1" ]]; then
  log_decision "ALLOW" "own-tenant"
  exit 0
fi

# Tenant path check FIRST (before the allowlist): a docs/ or scripts/ dir inside
# another tenant is still that tenant's data. Inside the workspace only the
# root-level tenants/ counts; outside it, any .../tenants/<slug>/ keeps counting.
TENANT_PATH=""
if [[ "$KIND" == "in" ]]; then
  [[ "$NORM_PATH" == tenants || "$NORM_PATH" == tenants/* ]] && TENANT_PATH="$NORM_PATH"
else
  [[ "$NORM_PATH" == */tenants/* || "$NORM_PATH" == */tenants ]] && TENANT_PATH="$NORM_PATH"
fi

if [[ -n "$TENANT_PATH" ]]; then
  TARGET_TENANT=$(printf '%s' "$TENANT_PATH" | sed -n 's|.*/tenants/\([^/][^/]*\).*|\1|p;s|^tenants/\([^/][^/]*\).*|\1|p' | head -1)

  if [[ -z "$TARGET_TENANT" ]]; then
    # tenants/ root itself — allow
    log_decision "ALLOW" "tenants-root"
    exit 0
  fi

  if [[ "$TARGET_TENANT" == "$ACTIVE_TENANT" ]]; then
    log_decision "ALLOW" "own-tenant"
    exit 0
  fi

  # Cross-tenant access → BLOCK
  block_cross "cross-tenant" "$TARGET_TENANT"
fi

# Allowlist: Core dirs — permitted regardless of tenant (never inside a tenant:
# handled above)
case "$NORM_PATH" in
  */.claude/*|.claude/*|*/scripts/*|scripts/*|*/docs/*|docs/*|*/tests/*|tests/*|*/output/*|output/*)
    log_decision "ALLOW" "core-dir"
    exit 0
    ;;
esac

# Outside tenants/ and outside Core allowlist → allow (project-level files, etc.)
log_decision "ALLOW" "non-tenant"
exit 0
