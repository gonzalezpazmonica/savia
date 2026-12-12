#!/usr/bin/env bash
# agents-catalog-sync.sh — SE-047 Slice 1 agents catalog auto-sync.
#
# Genera tabla canónica desde `.opencode/agents/*.md` frontmatter y la
# compara con / sincroniza en `docs/rules/domain/agents-catalog.md`.
#
# Elimina el drift: "catalog dice 56 agents, reales 65+" (audit D5).
#
# Usage:
#   agents-catalog-sync.sh --check              # exit 1 si drift detectado
#   agents-catalog-sync.sh --generate           # print tabla a stdout
#   agents-catalog-sync.sh --apply              # reescribe catalog
#   agents-catalog-sync.sh --json
#
# Exit codes:
#   0 — en sync (o --generate / --apply exitoso)
#   1 — drift detectado (--check)
#   2 — usage error
#
# Ref: SE-047, audit-arquitectura-20260420.md D5
# Safety: solo --apply escribe, resto es read-only. set -uo pipefail.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

MODE=""
JSON=0
CATALOG_PATH="${CATALOG_PATH:-$PROJECT_ROOT/docs/rules/domain/agents-catalog.md}"
# SE-073: source of truth = .opencode/agents/ (consistent with
# scripts/agents-md-generate.sh). Override via AGENTS_DIR for tests.
AGENTS_DIR="${AGENTS_DIR:-$PROJECT_ROOT/.opencode/agents}"

usage() {
  cat <<EOF
Usage:
  $0 --check | --generate | --apply [--json]

Modes:
  --check        Exit 1 if agents-catalog.md out of sync with .opencode/agents/
  --generate     Print generated table to stdout (no write)
  --apply        Rewrite docs/rules/domain/agents-catalog.md (atomic)

Optional:
  --json         JSON output

Ref: SE-047. Source of truth = .opencode/agents/*.md frontmatter.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) MODE="check"; shift ;;
    --generate) MODE="generate"; shift ;;
    --apply) MODE="apply"; shift ;;
    --json) JSON=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown arg '$1'" >&2; exit 2 ;;
  esac
done

[[ -z "$MODE" ]] && { echo "ERROR: --check / --generate / --apply required" >&2; exit 2; }
[[ ! -d "$AGENTS_DIR" ]] && { echo "ERROR: agents dir not found: $AGENTS_DIR" >&2; exit 2; }

# Extract frontmatter field
extract_field() {
  local file="$1" field="$2"
  awk -v f="$field:" '
    NR==1 && $0=="---" {inside=1; next}
    inside && $0=="---" {exit}
    inside && $1==f {sub(/^[^:]+:/, ""); sub(/^[ \t]+/, ""); gsub(/^"|"$/, ""); print; exit}
  ' "$file" 2>/dev/null
}

# Build table
TABLE_HEADER="| Agent | Tier | Description |"
TABLE_SEP="|---|---|---|"

generate_table() {
  echo "$TABLE_HEADER"
  echo "$TABLE_SEP"
  for f in "$AGENTS_DIR"/*.md; do
    [[ -f "$f" ]] || continue
    local name model desc
    name=$(extract_field "$f" "name")
    model=$(extract_field "$f" "model_tier")
    desc=$(extract_field "$f" "description")
    # Fallback: filename
    name="${name:-$(basename "$f" .md)}"
    # Truncate long desc
    desc=$(echo "$desc" | head -c 120 | tr '\n' ' ' | sed 's/|/\\|/g')
    model="${model:-(default)}"
    echo "| $name | $model | $desc |"
  done | sort
}

# SE-483: capacidad de cada agente (metaorquestación primero; proyectos es un
# dominio más). Clasificación determinista por nombre; lo no clasificado cae
# en «Dominios especializados», nunca se pierde.
classify_agent() {
  case "$1" in
    *-orchestrator|fix-assigner|reconciler|commit-guardian) echo "1|Metaorquestación (orquestadores y despacho)" ;;
    *-judge|*-validator|feasibility-probe) echo "2|Tribunales y verificación" ;;
    model-upgrade-auditor|drift-auditor) echo "3|Investigación y mejora continua" ;;
    *-digest|context-dome-manager|memory-agent|meeting-*|code-twin-agent) echo "4|Conocimiento" ;;
    *-developer|architect|diagram-architect|code-reviewer|test-*|frontend-test-runner|web-e2e-tester|visual-qa-agent|security-*|pentester|confidentiality-auditor|infrastructure-agent|sdd-spec-writer|tech-writer) echo "5|Desarrollo y seguridad" ;;
    azure-devops-operator|business-analyst) echo "6|Proyectos (dominio de gestión de proyectos)" ;;
    *) echo "7|Dominios especializados" ;;
  esac
}

generate_capabilities() {
  local f name
  for f in "$AGENTS_DIR"/*.md; do
    [[ -f "$f" ]] || continue
    name=$(extract_field "$f" "name"); name="${name:-$(basename "$f" .md)}"
    printf '%s|%s\n' "$(classify_agent "$name")" "$name"
  done | LC_ALL=C sort -t'|' -k1,1n -k3,3 | awk -F'|' '
    $2 != cur { if (cur != "") printf "\n"; cur = $2; printf "- **%s**: %s", $2, $3; next }
    { printf ", %s", $3 }
    END { if (cur != "") printf "\n" }'
}

TOTAL=$(ls "$AGENTS_DIR"/*.md 2>/dev/null | wc -l)
TABLE=$(generate_table)

case "$MODE" in
  generate)
    echo "$TABLE"
    exit 0
    ;;
  check)
    [[ ! -f "$CATALOG_PATH" ]] && {
      if [[ "$JSON" -eq 1 ]]; then
        echo "{\"verdict\":\"FAIL\",\"total_agents\":$TOTAL,\"catalog_missing\":true}"
      else
        echo "FAIL: catalog not found at $CATALOG_PATH"
      fi
      exit 1
    }
    # Compare CONTENT (not just counts): generated rows vs catalog rows.
    catalog_body=$(awk -v h="$TABLE_HEADER" '$0==h {on=1; next} on && /^\|/ {print} on && !/^\|/ {on=0}' "$CATALOG_PATH" 2>/dev/null | grep -vxF "$TABLE_SEP" | LC_ALL=C sort)
    catalog_rows=$(printf '%s' "$catalog_body" | grep -c . || true)
    expected_body=$(printf '%s\n' "$TABLE" | tail -n +3 | LC_ALL=C sort)
    drift=0
    [[ "$catalog_body" != "$expected_body" ]] && drift=1
    if [[ "$JSON" -eq 1 ]]; then
      echo "{\"verdict\":$([ "$drift" -eq 0 ] && echo '"PASS"' || echo '"FAIL"'),\"total_agents\":$TOTAL,\"catalog_rows\":$catalog_rows,\"drift\":$drift}"
    else
      echo "=== SE-047 Agents Catalog Sync Check ==="
      echo ""
      echo "Agents on disk: $TOTAL"
      echo "Catalog rows:   $catalog_rows"
      if [[ "$drift" -eq 0 ]]; then
        echo "VERDICT: PASS"
      else
        echo "VERDICT: FAIL (drift detected)"
        echo ""
        echo "Fix: bash $0 --apply"
      fi
    fi
    exit "$drift"
    ;;
  apply)
    # SE-220: preserve existing YAML frontmatter (context_tier, token_budget)
    # if present. SPEC-181 enforces these fields in docs/rules/domain/*.md.
    tmp=$(mktemp)
    if [[ -f "$CATALOG_PATH" ]] && head -1 "$CATALOG_PATH" 2>/dev/null | grep -q '^---$'; then
      python3 - "$CATALOG_PATH" "$tmp" <<'PY_FM' 2>/dev/null
import sys
src_fm, dst_fm = sys.argv[1], sys.argv[2]
with open(src_fm, 'r', encoding='utf-8') as f:
    lines = f.readlines()
out = []
if lines and lines[0].rstrip() == '---':
    out.append(lines[0])
    for ln in lines[1:]:
        out.append(ln)
        if ln.rstrip() == '---':
            break
    out.append('\n')
with open(dst_fm, 'w', encoding='utf-8') as f:
    f.writelines(out)
PY_FM
    fi
    cat >> "$tmp" <<HEADER
# Agents Catalog (auto-generated by scripts/agents-catalog-sync.sh)

> Generated: $(date -u +%Y-%m-%dT%H:%M:%SZ) · Total: $TOTAL agents
> Source of truth: \`.opencode/agents/*.md\` frontmatter
> Ref: SE-047, docs/rules/domain/autonomous-safety.md

## Por capacidad

HEADER
    generate_capabilities >> "$tmp"
    printf '\n## Catálogo completo\n\n' >> "$tmp"
    echo "$TABLE" >> "$tmp"
    mkdir -p "$(dirname "$CATALOG_PATH")"
    mv "$tmp" "$CATALOG_PATH"
    if [[ "$JSON" -eq 1 ]]; then
      echo "{\"action\":\"applied\",\"path\":\"$CATALOG_PATH\",\"total_agents\":$TOTAL}"
    else
      echo "Applied: $CATALOG_PATH ($TOTAL agents)"
    fi
    exit 0
    ;;
esac
