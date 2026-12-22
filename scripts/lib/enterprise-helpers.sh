#!/usr/bin/env bash
# enterprise-helpers.sh — Sourceable helpers for Enterprise module checks
# SPEC: SE-010 Migration Path
#
# Source this file from hooks or scripts that need to check module state:
#   source scripts/lib/enterprise-helpers.sh
#   if enterprise_enabled "multi-tenant"; then ... fi

ENTERPRISE_MANIFEST="${CLAUDE_PROJECT_DIR:-.}/.claude/enterprise/manifest.json"

# Códigos de salida de enterprise_enabled:
#   0 = módulo activado
#   1 = deshabilitado (manifiesto ausente, o presente con el módulo desactivado)
#   2 = error: manifiesto presente pero ilegible o inválido (mensaje a stderr).
#       El llamador debe tratarlo como bloqueo, nunca como permiso.
enterprise_enabled() {
  local module="$1" rc
  [[ ! -f "$ENTERPRISE_MANIFEST" ]] && return 1
  python3 -c "
import json,sys
try:
    d=json.load(open(sys.argv[1]))
    m=d.get('modules',{}).get(sys.argv[2],{})
    enabled=bool(m.get('enabled'))
except Exception as e:
    print('enterprise manifest unreadable or invalid: %s' % e, file=sys.stderr)
    sys.exit(2)
sys.exit(0 if enabled else 1)
" "$ENTERPRISE_MANIFEST" "$module"
  rc=$?
  case "$rc" in
    0|1) return "$rc" ;;
    *) return 2 ;;
  esac
}

enterprise_version() {
  [[ ! -f "$ENTERPRISE_MANIFEST" ]] && echo "none" && return
  python3 -c "import sys; import json; print(json.load(open(sys.argv[1])).get('version','none'))" "$ENTERPRISE_MANIFEST" 2>/dev/null || echo "none"
}

enterprise_mode() {
  [[ ! -f "$ENTERPRISE_MANIFEST" ]] && echo "community" && return
  local enabled
  enabled=$(python3 -c "import sys; import json; print(sum(1 for m in json.load(open(sys.argv[1])).get('modules',{}).values() if m.get('enabled')))" "$ENTERPRISE_MANIFEST" 2>/dev/null) || enabled="0"
  [[ "$enabled" -gt 0 ]] && echo "enterprise" || echo "community"
}
