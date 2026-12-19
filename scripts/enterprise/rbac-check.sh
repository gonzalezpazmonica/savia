#!/usr/bin/env bash
# rbac-check.sh — Verify if a user has permission to run a command in a tenant
set -uo pipefail
# SPEC: SE-002 Extension Points / SPEC-SE-002 Multi-Tenant
#
# Usage:
#   scripts/enterprise/rbac-check.sh --user SLUG --command CMD --tenant SLUG
#
# Output JSON: {allowed: bool, role: str, command: str, reason: str, tenant: str}
#
# Exit codes:
#   0 — allowed
#   1 — denied or error

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

# ---------- arg parsing ----------
USER_SLUG=""
COMMAND_ARG=""
TENANT_SLUG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --user)    USER_SLUG="$2";    shift 2 ;;
    --command) COMMAND_ARG="$2";  shift 2 ;;
    --tenant)  TENANT_SLUG="$2";  shift 2 ;;
    --help|-h)
      echo "Usage: rbac-check.sh --user SLUG --command CMD --tenant SLUG"
      exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [[ -z "$USER_SLUG" || -z "$COMMAND_ARG" || -z "$TENANT_SLUG" ]]; then
  python3 -c "import json; print(json.dumps({'allowed': False, 'error': 'missing required arguments: --user, --command, --tenant', 'role': '', 'command': '', 'reason': 'invalid-args', 'tenant': ''}))"
  exit 1
fi

RBAC_FILE="$PROJECT_DIR/tenants/$TENANT_SLUG/rbac.yaml"

if [[ ! -f "$RBAC_FILE" ]]; then
  python3 -c "
import json, sys
print(json.dumps({'allowed': False, 'role': '', 'command': sys.argv[1],
  'reason': 'tenant-not-found', 'tenant': sys.argv[2],
  'error': f'rbac.yaml not found at tenants/{sys.argv[2]}/rbac.yaml'}))
" "$COMMAND_ARG" "$TENANT_SLUG"
  exit 1
fi

# ---------- check via Python (PyYAML) ----------
# Programa constante con heredoc entre comillas: los datos llegan por argv (L2).
# Toda forma inesperada deniega con JSON (L10, fallo cerrado).
python3 -I - "$RBAC_FILE" "$USER_SLUG" "$COMMAND_ARG" "$TENANT_SLUG" <<'PYEOF'
import json, sys, os

try:
    import yaml
    HAS_YAML = True
except ImportError:
    HAS_YAML = False

rbac_file, user_slug, command, tenant = sys.argv[1:5]

def deny(reason, role='', error=None):
    d = {'allowed': False, 'role': role, 'command': command,
         'reason': reason, 'tenant': tenant}
    if error is not None:
        d['error'] = error
    print(json.dumps(d))
    sys.exit(1)

def fnmatch_pattern(pattern, command):
    """Simple glob matching: * matches any sequence."""
    import fnmatch
    return fnmatch.fnmatch(command, pattern)

def role_allows(roles, role_name, command, visited=None):
    """Recursively check if a role allows a command (with inheritance)."""
    if visited is None:
        visited = set()
    if role_name in visited:
        return False
    visited.add(role_name)

    role = roles.get(role_name, {})
    commands = role.get('commands', [])
    for pat in commands:
        if fnmatch_pattern(pat, command):
            return True

    inherited = role.get('inherits')
    if inherited:
        if isinstance(inherited, str):
            inherited = [inherited]
        for parent in inherited:
            if role_allows(roles, parent, command, visited):
                return True
    return False

if not HAS_YAML:
    # Sin parser no hay decision: deniega (antes, mencionar el comando en el
    # fichero bastaba para permitir).
    deny('pyyaml-unavailable', error='PyYAML not installed — cannot parse rbac.yaml')

try:
    with open(rbac_file) as f:
        rbac = yaml.safe_load(f)
except Exception as e:
    deny('rbac-parse-error', error=str(e))

try:
    roles = rbac.get('roles', {}) or {}
    users = rbac.get('users', {}) or {}
    if not isinstance(roles, dict) or not isinstance(users, dict):
        raise TypeError('roles/users must be mappings')
    # Look up user role
    user_info = users.get(user_slug, {}) or {}
    user_role = user_info.get('role', '') if isinstance(user_info, dict) else ''
    if not isinstance(user_role, str):
        raise TypeError('role must be a string')
except Exception as e:
    deny('rbac-parse-error', error=str(e))

if not user_role:
    deny('user-not-found', error=f"User '{user_slug}' not found in rbac.yaml")

try:
    allowed = role_allows(roles, user_role, command) is True
except Exception as e:
    deny('rbac-parse-error', role=user_role, error=str(e))
if not allowed:
    deny('role-denied', role=user_role)

print(json.dumps({'allowed': True, 'role': user_role, 'command': command,
    'reason': 'role-allowed', 'tenant': tenant}))
sys.exit(0)
PYEOF
