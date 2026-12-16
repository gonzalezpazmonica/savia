#!/usr/bin/env bash
# azure-devops-adapter.sh — Sync local backlog with Azure DevOps
# Usage: ./scripts/sync-adapters/azure-devops-adapter.sh <pull|push|diff> [options]
# Requires: AZURE_DEVOPS_ORG_URL, PAT file, project name
# ─────────────────────────────────────────────────────────────────
set -uo pipefail
cat /dev/stdin > /dev/null 2>&1 || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${SCRIPT_DIR}/../.."
source "$SCRIPT_DIR/adapter-interface.sh"

PROVIDER="azure-devops"
PAT_FILE="${HOME}/.azure/devops-pat"
ORG_URL="${AZURE_DEVOPS_ORG_URL:-}"
PROJECT="" BACKLOG=""
ITERATION_PATH="${AZURE_DEVOPS_ITERATION_PATH:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    pull|push|diff) ACTION="$1"; shift ;;
    --project) PROJECT="$2"; shift 2 ;;
    --backlog) BACKLOG="$2"; shift 2 ;;
    --iteration-path) ITERATION_PATH="$2"; shift 2 ;;
    *) shift ;;
  esac
done

# ── Validate prerequisites ──
validate() {
  [ -z "$ORG_URL" ] && { echo "Error: AZURE_DEVOPS_ORG_URL not set" >&2; exit 1; }
  [ ! -f "$PAT_FILE" ] && { echo "Error: PAT file not found: $PAT_FILE" >&2; exit 1; }
  [ -z "$PROJECT" ] && { echo "Error: --project required" >&2; exit 1; }
  [ -z "$BACKLOG" ] && BACKLOG="${ROOT}/projects/${PROJECT}/backlog"
  [ ! -d "$BACKLOG" ] && { echo "Error: Backlog not found: $BACKLOG" >&2; exit 1; }
}

# ── API call helper (PAT por stdin, nunca en argv; Regla 1) ──
az_api() {
  local path="$1"
  api_curl "" "$(cat "$PAT_FILE")" \
    -H "Content-Type: application/json" \
    "${ORG_URL}/${PROJECT}/_apis/${path}&api-version=7.1"
}

# ── Ruta de iteracion (Regla 2): parametro > env > ITERATION_PATH_ROOT del proyecto ──
resolve_iteration_path() {
  if [ -z "$ITERATION_PATH" ]; then
    local cfg="${ROOT}/projects/${PROJECT}/CLAUDE.md"
    if [ -f "$cfg" ]; then
      ITERATION_PATH=$(grep -E '^ITERATION_PATH_ROOT[[:space:]]*=' "$cfg" | head -1 \
        | sed -E 's/^[^=]*=[[:space:]]*"([^"]*)".*/\1/; s/\\\\/\\/g')
    fi
  fi
  if [ -z "$ITERATION_PATH" ]; then
    echo "Error: iteration path requerida (Regla 2): usa --iteration-path, AZURE_DEVOPS_ITERATION_PATH o ITERATION_PATH_ROOT en projects/${PROJECT}/CLAUDE.md" >&2
    return 1
  fi
}

# ── Pull: download work items to local backlog ──
do_pull() {
  resolve_iteration_path || exit 1
  echo "Pulling from Azure DevOps: ${PROJECT}..."
  local wiql
  wiql=$(WIQL_PATH="$ITERATION_PATH" python3 -c '
import json, os
q = ("SELECT [System.Id],[System.Title],[System.State] FROM WorkItems "
     "WHERE [System.WorkItemType] = \x27Product Backlog Item\x27 "
     "AND [System.IterationPath] UNDER \x27" + os.environ["WIQL_PATH"].replace("\x27", "\x27\x27") + "\x27 "
     "ORDER BY [System.CreatedDate] DESC")
print(json.dumps({"query": q}))') || { echo "Error: no se pudo construir la WIQL" >&2; exit 1; }
  local response
  response=$(api_curl "" "$(cat "$PAT_FILE")" \
    -H "Content-Type: application/json" \
    -d "$wiql" \
    "${ORG_URL}/${PROJECT}/_apis/wit/wiql?api-version=7.1") \
    || { echo "Error: fallo de la API de Azure DevOps" >&2; exit 1; }

  local count
  count=$(printf '%s' "$response" | json_check "len(d['workItems']) if isinstance(d.get('workItems'),list) else (_ for _ in ()).throw(ValueError())") \
    || { echo "Error: respuesta de Azure DevOps no valida (no JSON o sin workItems)" >&2; exit 1; }
  echo "Found $count work items in Azure DevOps"
  echo "Pull complete. Items would be merged into: $BACKLOG/pbi/"
  sync_log "pull" "$PROVIDER" "all" "found_${count}"
}

# ── Push: upload local PBIs to Azure DevOps ──
do_push() {
  echo "Push to Azure DevOps: ${PROJECT}..."
  local pushed=0
  for f in "$BACKLOG"/pbi/PBI-*.md; do
    [ -f "$f" ] || continue
    local az_id; az_id=$(get_pbi_field "$f" "azure_devops_id")
    local title; title=$(get_pbi_field "$f" "title")
    local pbi_id; pbi_id=$(get_pbi_field "$f" "id")
    if [ -z "$az_id" ]; then
      echo "  NEW: $pbi_id — $title (would create in Azure DevOps)"
      pushed=$((pushed + 1))
    else
      echo "  SYNC: $pbi_id — $title (AB#${az_id})"
    fi
    sync_log "push" "$PROVIDER" "$pbi_id" "ok"
  done
  echo "Push complete. $pushed new items to create."
}

# ── Diff: show differences without applying ──
do_diff() {
  echo "Diff: local backlog vs Azure DevOps (${PROJECT})"
  echo ""
  local local_count=0
  for f in "$BACKLOG"/pbi/PBI-*.md; do
    [ -f "$f" ] || continue
    local_count=$((local_count + 1))
  done
  echo "Local PBIs: $local_count"
  echo "Remote: (requires API call — use 'pull' to fetch)"
  echo ""
  echo "| PBI | Azure DevOps ID | Status |"
  echo "|-----|-----------------|--------|"
  for f in "$BACKLOG"/pbi/PBI-*.md; do
    [ -f "$f" ] || continue
    local pbi_id az_id
    pbi_id=$(get_pbi_field "$f" "id")
    az_id=$(get_pbi_field "$f" "azure_devops_id")
    if [ -z "$az_id" ]; then
      echo "| $pbi_id | — | local_only |"
    else
      echo "| $pbi_id | AB#$az_id | synced |"
    fi
  done
}

validate
case "${ACTION:-diff}" in
  pull) do_pull ;;
  push) do_push ;;
  diff) do_diff ;;
  *) echo "Usage: $0 <pull|push|diff> --project NAME" >&2; exit 1 ;;
esac
