#!/usr/bin/env bash
set -uo pipefail
# egress-gate.sh — SE-273 S3: Egress control gate
# deny-by-default. Blocked requests are logged for S6 trajectory detection.
# Master switch: SAVIA_EGRESS_GATE=off
#
# Acciones: check <dominio> [protocolo] | init | propose <dominio> <motivo> | status
# `check` y `status` SOLO leen: sin política → denegado, nada se crea.
# `init` es la única acción que crea la política (no pisa ficheros ni enlaces).

ROOT="${PROJECT_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
ENGAGEMENT_DIR="${ROOT}/engagements"
ALLOWLIST="${EGRESS_ALLOWLIST:-${ENGAGEMENT_DIR}/default/egress.yaml}"
EGRESS_LOG="${ROOT}/output/egress-denials.jsonl"
PROPOSALS="${ROOT}/output/egress-proposals.md"
ACTION="${1:-}"; DOMAIN="${2:-}"; EXTRA="${3:-}"

[[ "${SAVIA_EGRESS_GATE:-on}" == "off" ]] && exit 0
mkdir -p "$(dirname "$EGRESS_LOG")" 2>/dev/null || true

# Solo nombres de host o IPv4 literales; cualquier otra cosa se deniega antes de
# tocar el allowlist (hueco G3: el dominio llegaba interpolado en código Python).
valid_domain() { [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]{0,252})$ && "$1" != *..* ]]; }
valid_protocol() { [[ "$1" =~ ^[a-z][a-z0-9+.-]{0,15}$ ]]; }

do_init() {
  local dir tmp
  dir="$(dirname "$ALLOWLIST")"
  if [[ -e "$ALLOWLIST" || -L "$ALLOWLIST" ]]; then
    echo "ERROR: la política ya existe ($ALLOWLIST); init no la reemplaza" >&2
    return 1
  fi
  if [[ -L "$dir" ]]; then
    echo "ERROR: el directorio de la política es un enlace simbólico; init no lo sigue" >&2
    return 1
  fi
  mkdir -p "$dir" || return 1
  tmp=$(mktemp "$dir/.egress-init.XXXXXX") || return 1
  cat > "$tmp" << 'YAML'
# egress.yaml — Egress allowlist (SE-273 S3)
# deny-by-default. Operator edits this file to add domains.
# Savia proposes additions via: bash scripts/egress-gate.sh propose <domain> <reason>
domains:
  - domain: github.com
    protocols: [https]
    purpose: "Code hosting, PRs"
    added_by: operator
  - domain: api.github.com
    protocols: [https]
    purpose: "GitHub API"
    added_by: operator
  - domain: raw.githubusercontent.com
    protocols: [https]
    purpose: "Raw content"
    added_by: operator
  - domain: registry.npmjs.org
    protocols: [https]
    purpose: "npm registry"
    added_by: operator
  - domain: pypi.org
    protocols: [https]
    purpose: "PyPI"
    added_by: operator
  - domain: dev.azure.com
    protocols: [https]
    purpose: "Azure DevOps"
    added_by: operator
  - domain: localhost
    protocols: [http, https]
    purpose: "Local dev"
    added_by: operator
  - domain: 127.0.0.1
    protocols: [http, https]
    purpose: "Loopback"
    added_by: operator
isolated_by_default: false
YAML
  # ln no sobrescribe: falla si el destino existe (también si es un enlace).
  if ln "$tmp" "$ALLOWLIST" 2>/dev/null; then
    command rm -f "$tmp"
    echo "Política creada: $ALLOWLIST"
    return 0
  fi
  command rm -f "$tmp"
  echo "ERROR: no se pudo crear la política sin reemplazar nada ($ALLOWLIST)" >&2
  return 1
}

# Lector único de la política (check y status): valida el documento COMPLETO
# antes de decidir. Salidas: 0 = permitido/ok, 1 = no coincide, 3 = política
# ausente, ilegible, inválida o PyYAML no disponible (siempre fail-closed).
# Uso: policy_eval check <dominio> <protocolo> | policy_eval count
policy_eval() {
  python3 - "$ALLOWLIST" "$@" <<'PYEOF' 2>/dev/null
import re, sys
try:
    import yaml
except Exception:
    sys.exit(3)
path, mode = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding="utf-8") as f:
        config = yaml.safe_load(f)
except Exception:
    sys.exit(3)
if not isinstance(config, dict) or not isinstance(config.get("domains"), list):
    sys.exit(3)
if not isinstance(config.get("isolated_by_default", False), bool):
    sys.exit(3)
host_re = re.compile(r"^[A-Za-z0-9]([A-Za-z0-9.-]{0,252})$")
proto_re = re.compile(r"^([a-z][a-z0-9+.-]{0,15}|\*)$")
entries = []
for entry in config["domains"]:                 # validar TODO antes de decidir
    if not isinstance(entry, dict):
        sys.exit(3)
    d = entry.get("domain")
    protos = entry.get("protocols") or []
    if not isinstance(d, str) or not host_re.match(d) or ".." in d:
        sys.exit(3)                              # incluye comodines '*.x': no soportados
    if not isinstance(protos, list) or not all(isinstance(p, str) and proto_re.match(p) for p in protos):
        sys.exit(3)
    entries.append((d, protos))
if mode == "count":
    print(len(entries)); sys.exit(0)
domain, protocol = sys.argv[3], sys.argv[4]
if config.get("isolated_by_default", False):
    sys.exit(1)
for d, protos in entries:
    if d == domain and (protocol in protos or "*" in protos):
        sys.exit(0)
sys.exit(1)
PYEOF
}

# Fail-closed: política ausente, YAML malformado, estructura inesperada o
# PyYAML ausente → denegado. Nada de lista de reserva permisiva ni de crearla.
do_check() {
  local domain="$1"
  local protocol="${2:-https}"
  if ! valid_domain "$domain" || ! valid_protocol "$protocol"; then
    echo "DENIED: dominio o protocolo con formato no válido" >&2
    return 1
  fi
  if [[ ! -f "$ALLOWLIST" || -L "$ALLOWLIST" ]]; then
    echo "DENIED: sin política de egreso ($ALLOWLIST); fail-closed. Inicialízala con: $0 init" >&2
    return 1
  fi
  local rc=0
  policy_eval check "$domain" "$protocol" || rc=$?
  case "$rc" in
    0) return 0 ;;
    1) return 1 ;;
    *) echo "DENIED: política ilegible, inválida o PyYAML ausente ($ALLOWLIST); fail-closed" >&2
       return 1 ;;
  esac
}

# Registro JSON serializado por json.dumps (nada de interpolar el agente).
# Un fallo de escritura se avisa aparte y NO cambia el veredicto de denegación.
log_denial() {
  local d p
  if valid_domain "$1"; then d="$1"; else d="<invalid>"; fi
  if valid_protocol "$2"; then p="$2"; else p="<invalid>"; fi
  local line
  line=$(python3 - "$d" "$p" "${SAVIA_ACTIVE_AGENT:-unknown}" <<'PYEOF'
import json, sys, datetime
d, p, a = sys.argv[1:4]
print(json.dumps({"ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                  "domain": d, "protocol": p, "agent": a, "verdict": "denied"},
                 ensure_ascii=True, separators=(",", ":")))
PYEOF
  ) || line=""
  if [[ -z "$line" ]] || ! printf '%s\n' "$line" >> "$EGRESS_LOG" 2>/dev/null; then
    echo "AVISO: no se pudo escribir el registro de denegaciones ($EGRESS_LOG); la denegación se mantiene" >&2
  fi
}

# Texto libre de la propuesta: sin credenciales, sin enlaces activos ni Markdown.
sanitize_text() {
  python3 - "$1" <<'PYEOF'
import re, sys
t = sys.argv[1]
t = re.sub(r"(?i)\b(?:ghp|gho|ghs|ghu|ghr|github_pat|glpat|sk|xox[a-z])[-_][A-Za-z0-9_-]{10,}", "[REDACTADO]", t)
t = re.sub(r"(?i)\b(bearer|basic|token|password|passwd|secret|api[-_]?key)\b\s*[:=]?\s*\S+", r"\1 [REDACTADO]", t)
t = re.sub(r"(?i)\b([a-z][a-z0-9+.-]*)://", lambda m: "hxxp" + m.group(1)[4:] + "[:]//" if m.group(1).lower().startswith("http") else m.group(1) + "[:]//", t)
t = re.sub(r"(?i)\bwww\.", "www[.]", t)
t = re.sub(r"[`\[\]()<>*_#|!\r\n\t]+", " ", t)
print(re.sub(r"\s+", " ", t).strip()[:300])
PYEOF
}

do_propose() {
  if ! valid_domain "$1"; then
    echo "ERROR: dominio con formato no válido; propuesta rechazada" >&2
    return 1
  fi
  local reason; reason=$(sanitize_text "$2") || { echo "ERROR: no se pudo sanear el motivo" >&2; return 1; }
  mkdir -p "$(dirname "$PROPOSALS")" || return 1
  {
    echo "## Proposal: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "- **Domain:** \`$1\`"
    echo "- **Justification:** $reason"
    echo "- **Status:** PENDING HUMAN APPROVAL"
    echo ""
  } >> "$PROPOSALS" || { echo "ERROR: no se pudo escribir la propuesta ($PROPOSALS)" >&2; return 1; }
  echo "PROPOSED: $1 — $reason (operator must approve in $ALLOWLIST)"
}

do_status() {
  echo "=== Egress Gate (SE-273 S3) ==="
  echo "Allowlist: $ALLOWLIST"
  local rc=0
  if [[ ! -f "$ALLOWLIST" ]]; then
    echo "Policy: MISSING (deny-all). Inicializa con: $0 init"
  else
    local count
    if count=$(policy_eval count); then
      echo "Domains: $count"
    else
      echo "Policy: UNREADABLE/INVALID (deny-all)"
      rc=1
    fi
  fi
  [[ -f "$EGRESS_LOG" ]] && echo "Denials: $(wc -l < "$EGRESS_LOG")" || echo "Denials: 0"
  [[ -f "$PROPOSALS" ]] && echo "Proposals: $PROPOSALS" || true
  return $rc
}

do_isolated_check() {
  [[ "${SAVIA_ISOLATED_MODE:-0}" == "1" ]] && return 0
  return 1
}

case "$ACTION" in
  check)
    [[ -z "$DOMAIN" ]] && echo "Usage: $0 check <domain> [protocol]" >&2 && exit 2
    if do_isolated_check; then
      log_denial "$DOMAIN" "${EXTRA:-https}"
      echo "ISOLATED: egress blocked" >&2; exit 1
    fi
    if do_check "$DOMAIN" "${EXTRA:-https}"; then exit 0
    else log_denial "$DOMAIN" "${EXTRA:-https}"; exit 1; fi
    ;;
  init) do_init ;;
  propose) do_propose "$DOMAIN" "$EXTRA" ;;
  status) do_status ;;
  isolated-check) do_isolated_check ;;
  *) echo "Usage: $0 {check|init|propose|status|isolated-check} [args...]" >&2; exit 2 ;;
esac
