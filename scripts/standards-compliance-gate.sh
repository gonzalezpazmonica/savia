#!/usr/bin/env bash
# standards-compliance-gate.sh — SE-311 S2: compuerta determinista de estandares
#
# Valida el diff FINAL (incluye ediciones manuales post-agente) contra los
# estandares de la organizacion, consolidando checks que antes vivian dispersos
# en la suite BATS. Determinista, re-ejecutable a mano, con --json y --report.
#
# Usage:
#   standards-compliance-gate.sh [--base <ref>] [--json] [--report <path>] [--check <name>]
#
# Checks (default todos):
#   file-size   docs/rules, comandos, agentes <= 150 lineas (excepciones doc)
#   skill-audit skill-catalog-audit.sh --json (fail == 0)
#   agent-schema agents-opencode-convert.sh --check (idempotente)
#   drift       claude-md-drift-check.sh + readme-drift + spec-status-drift
#   rules       validacion de reglas (resolucion de referencias minimas)
#   confid      confidentiality-scan.sh --pr-base de la BASE (--base o merge-base con origin/main), L7
#
# Exit: 0 = PASS, 1 = FAIL (con el check que fallo)

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${SLDC_GATE_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"

BASE_REF=""; JSON=0; REPORT=""; ONLY=""
CHECKS=(file-size skill-audit agent-schema drift rules confid)

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) BASE_REF="$2"; shift 2 ;;
    --json) JSON=1; shift ;;
    --report) REPORT="$2"; shift 2 ;;
    --check) ONLY="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "error: $1" >&2; usage ;;
  esac
done

RESULT=""; FAILED=""

# ── check: file-size ─────────────────────────────────────────────────────────
check_file_size() {
  local oversized=0 detail=""
  for f in "$ROOT"/.opencode/commands/*.md "$ROOT"/.opencode/agents/*.md "$ROOT"/docs/rules/domain/*.md; do
    [[ -f "$f" ]] || continue
    case "$(basename "$f")" in
      INDEX.md|savia-ethical-principles.md|enterprise-onboarding-protocol.md|enterprise-sovereign-deployment.md|meeting-participant-etiquette.md|portfolio-as-graph.en.md|meeting-digest.md|loop-state-schema.md|cross-frontend-coverage.md) continue ;;
    esac
    local lines; lines=$(wc -l < "$f")
    if [[ "$lines" -gt 150 ]]; then oversized=$((oversized+1)); detail="$detail $(basename "$f")($lines)"; fi
  done
  if [[ "$oversized" -eq 0 ]]; then echo "PASS"; else echo "FAIL: $oversized fichero(s) >150 lineas:$detail"; fi
}

# ── check: skill-audit ───────────────────────────────────────────────────────
check_skill_audit() {
  local out
  out=$("$SCRIPT_DIR/skill-catalog-audit.sh" --json 2>/dev/null)
  local fail; fail=$(echo "$out" | python3 -c "import json,sys; print(json.load(sys.stdin).get('fail',1))" 2>/dev/null || echo 1)
  if [[ "$fail" == "0" ]]; then echo "PASS"; else echo "FAIL: skill-catalog-audit reporta $fail FAIL"; fi
}

# ── check: agent-schema ──────────────────────────────────────────────────────
check_agent_schema() {
  local out
  out=$("$SCRIPT_DIR/agents-opencode-convert.sh" --check 2>&1)
  if echo "$out" | grep -q "in sync"; then echo "PASS"; else echo "FAIL: $out" | head -1; fi
}

# ── check: drift ─────────────────────────────────────────────────────────────
check_drift() {
  local fails="" out
  out=$("$SCRIPT_DIR/claude-md-drift-check.sh" 2>&1) || fails="$fails claude-md: ${out//$'\n'/; }"
  [[ -f "$SCRIPT_DIR/readme-drift-check.sh" ]] && { out=$("$SCRIPT_DIR/readme-drift-check.sh" 2>&1) || fails="$fails readme: ${out//$'\n'/; }"; }
  [[ -f "$SCRIPT_DIR/spec-status-drift-audit.sh" ]] && { out=$("$SCRIPT_DIR/spec-status-drift-audit.sh" 2>&1) || fails="$fails spec-status: ${out//$'\n'/; }"; }
  if [[ -z "$fails" ]]; then echo "PASS"; else echo "FAIL:$fails"; fi
}

# ── check: rules ─────────────────────────────────────────────────────────────
check_rules() {
  # Validacion minima: el CRITERIO/reglas clave referenciadas existen
  local missing=""
  [[ -f "$ROOT/docs/rules/domain/critical-rules-extended.md" ]] || missing="$missing critical-rules"
  [[ -f "$ROOT/docs/rules/domain/pm-config.md" ]] || missing="$missing pm-config"
  if [[ -z "$missing" ]]; then echo "PASS"; else echo "FAIL:$missing"; fi
}

# ── check: confid ────────────────────────────────────────────────────────────
check_confid() {
  # Exit code contract del scan: 0 = clean (incluye diff vacio), 1 = violaciones, 2 = error.
  # Grep de "CLEAN|PASSED" daba falso FAIL en push a main: diff vacio imprime "No content to scan."
  # L7: el escáner sale de la BASE (--base o, sin él, la base de merge con origin/main), como el job
  # «Confidentiality scan (PR)»: una PR que rebaja su escáner no pone en verde el gate que la juzga.
  # Sin base, sin escáner en la base o con git show fallido: FAIL, nunca el escáner del checkout.
  local rc=0 base="" tmp=""
  if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    "$SCRIPT_DIR/confidentiality-scan.sh" --pr >/dev/null 2>&1 || rc=$?
    if [[ $rc -eq 0 ]]; then echo "PASS (escáner del árbol de trabajo, no de la base: fuera de un repo git)"
    else echo "FAIL: scan de confidencialidad (escáner del árbol de trabajo, no de la base: fuera de un repo git)"; fi
    return 0
  fi
  if [[ -n "$BASE_REF" ]]; then
    base=$(git -C "$ROOT" rev-parse --verify --quiet "$BASE_REF^{commit}") \
      || { echo "FAIL: base desconocida: $BASE_REF; no hay escáner de confianza"; return 0; }
  else
    base=$(git -C "$ROOT" merge-base origin/main HEAD 2>/dev/null) \
      || { echo "FAIL: no se pudo resolver la base de merge con origin/main; no hay escáner de confianza"; return 0; }
  fi
  # La librería antes que el temporal: si falta, no queda un temporal huérfano sin poder borrarlo.
  # shellcheck source=lib/path-contain.sh
  source "$SCRIPT_DIR/lib/path-contain.sh" 2>/dev/null \
    || { echo "FAIL: falta $SCRIPT_DIR/lib/path-contain.sh; no se puede contener el temporal del escáner de la base"; return 0; }
  local tmproot="${RUNNER_TEMP:-${XDG_CACHE_HOME:-$HOME/.cache}/savia-gate-tmp}"
  mkdir -p "$tmproot" && tmp=$(mktemp -d "$tmproot/confid.XXXXXX") \
    || { echo "FAIL: no se pudo crear el directorio temporal del escáner de la base"; return 0; }
  require_contained "$tmproot" "$tmp" \
    || { echo "FAIL: temporal del escáner de la base fuera de $tmproot: $tmp"; return 0; }
  if ! git -C "$ROOT" show "$base:scripts/confidentiality-scan.sh" > "$tmp/confidentiality-scan.sh" 2>/dev/null; then
    safe_rm_rf "$tmproot" "$tmp"; echo "FAIL: la base ${base:0:12} no tiene scripts/confidentiality-scan.sh (o git show falló)"; return 0
  fi
  if ! grep -q -- '--pr-base)' "$tmp/confidentiality-scan.sh"; then
    safe_rm_rf "$tmproot" "$tmp"; echo "FAIL: el escáner de la base ${base:0:12} no tiene el modo --pr-base"; return 0
  fi
  TMPDIR="$tmp" bash "$tmp/confidentiality-scan.sh" --pr-base "$base" --repo "$ROOT" >/dev/null 2>&1 || rc=$?
  safe_rm_rf "$tmproot" "$tmp"
  if [[ $rc -eq 0 ]]; then echo "PASS (escáner de la base ${base:0:12})"
  else echo "FAIL: scan de confidencialidad (escáner de la base ${base:0:12})"; fi
}

run_check() {
  case "$1" in
    file-size) check_file_size ;;
    skill-audit) check_skill_audit ;;
    agent-schema) check_agent_schema ;;
    drift) check_drift ;;
    rules) check_rules ;;
    confid) check_confid ;;
  esac
}

# ── ejecutar ─────────────────────────────────────────────────────────────────
SELECTED=("${CHECKS[@]}")
if [[ -n "$ONLY" ]]; then
  valid=0; for c in "${CHECKS[@]}"; do [[ "$c" == "$ONLY" ]] && valid=1; done
  if [[ "$valid" == "0" ]]; then echo "error: check desconocido: $ONLY (validos: ${CHECKS[*]})" >&2; exit 2; fi
  SELECTED=("$ONLY")
fi

for c in "${SELECTED[@]}"; do
  R=$(run_check "$c")
  RESULT="${RESULT}${c}: ${R}"$'\n'
  if [[ "$R" != PASS* ]]; then FAILED="$FAILED $c"; fi
done

if [[ -n "$REPORT" ]]; then
  { echo "# Standards Compliance Gate — reporte"; echo ""; echo "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; echo ""; echo -e "$RESULT"; echo "VERDICT: ${FAILED:+FAIL}$([[ -z "$FAILED" ]] && echo PASS)"; } > "$REPORT"
fi

if [[ "$JSON" == "1" ]]; then
  python3 - "$RESULT" "$FAILED" <<'PY'
import json, sys
result, failed = sys.argv[1], sys.argv[2].strip()
checks = {}
details = {}
for line in result.strip().split("\n"):
    if ": " in line:
        name, status = line.split(": ", 1)
        checks[name] = "PASS" if status.startswith("PASS") else "FAIL"
        if not status.startswith("PASS"):
            details[name] = status
print(json.dumps({"verdict": "PASS" if not failed else "FAIL", "failed": failed.split() if failed else [], "checks": checks, "details": details}, indent=2))
PY
else
  echo -e "$RESULT"
  if [[ -n "$FAILED" ]]; then echo "VERDICT: FAIL ($FAILED)"; else echo "VERDICT: PASS"; fi
fi

[[ -z "$FAILED" ]] && exit 0 || exit 1
