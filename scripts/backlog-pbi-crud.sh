#!/usr/bin/env bash
# backlog-pbi-crud.sh — Create, read, update, archive PBIs in local backlog
# Usage: ./scripts/backlog-pbi-crud.sh <create|read|update|archive|list> [options]
# ─────────────────────────────────────────────────────────────────────────
set -uo pipefail
cat /dev/stdin > /dev/null 2>&1 || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${SCRIPT_DIR}/.."
TEMPLATES="${ROOT}/.claude/templates/backlog"

# ── Edición literal (clase L4) ────────────────────────────────────────────
# Ningún dato del usuario entra en el programa sed/awk: los valores viajan por
# ENVIRON (sin regex ni escapes) y se sustituyen con index/substr.
#   lit <modo> <desde> <hacia>   filtro stdin→stdout
#     all   todas las apariciones de <desde> por <hacia>
#     first la primera aparición de cada línea
#     tail  desde la primera aparición hasta fin de línea → <hacia>
#     head  igual que tail, pero solo si la línea EMPIEZA por <desde>
lit() {
  LIT_MODE="$1" LIT_FROM="$2" LIT_TO="$3" awk '
    BEGIN { m = ENVIRON["LIT_MODE"]; f = ENVIRON["LIT_FROM"]; t = ENVIRON["LIT_TO"]; n = length(f) }
    {
      s = $0; i = (n > 0) ? index(s, f) : 0
      if (m == "head" && i != 1) i = 0
      if (i == 0) { print s; next }
      if (m == "tail" || m == "head") { print substr(s, 1, i - 1) t; next }
      out = ""
      do { out = out substr(s, 1, i - 1) t; s = substr(s, i + n); i = index(s, f) } while (m == "all" && i > 0)
      print out s
    }'
}

# inplace <fichero> <orden…>: aplica el filtro y reescribe conservando permisos
inplace() {
  local f="$1"; shift
  local tmp; tmp="$(mktemp "${f}.XXXXXX")" || return 1
  if "$@" < "$f" > "$tmp"; then cat "$tmp" > "$f"; rm -f "$tmp"
  else rm -f "$tmp"; return 1; fi
}

# Expresión cerrada para valores que acaban en el YAML: una sola línea, sin
# caracteres de control (un salto de línea forjaría campos nuevos).
one_line() {  # one_line <nombre> <valor>
  if [[ "$2" =~ [[:cntrl:]] ]]; then
    echo "Error: $1 must be a single line without control characters" >&2; exit 1
  fi
}

find_backlog() {
  local project="${1:-}"
  local path=""
  if [ -n "$project" ]; then
    path="${ROOT}/projects/${project}/backlog"
  else
    for p in "${ROOT}"/projects/*/backlog; do
      [ -d "$p" ] && path="$p" && break
    done
  fi
  [ -d "$path" ] && echo "$path" || { echo "Error: No backlog found" >&2; exit 1; }
}

next_id() {
  local config="$1/_config.yaml"
  local counter
  counter=$(grep 'id_counter:' "$config" 2>/dev/null | grep -oP '\d+' || echo "0")
  [[ "$counter" =~ ^[0-9]+$ ]] || { echo "Error: invalid id_counter in $config" >&2; exit 1; }
  counter=$((10#$counter + 1))
  if [ -f "$config" ]; then
    inplace "$config" lit tail "id_counter:" "id_counter: ${counter}" || exit 1
  fi
  printf "%03d" "$counter"
}

cmd_create() {
  local project="" title="" type="User Story" priority="3-Medium"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --project) project="$2"; shift 2 ;;
      --title) title="$2"; shift 2 ;;
      --type) type="$2"; shift 2 ;;
      --priority) priority="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  [ -z "$title" ] && { echo "Error: --title required" >&2; exit 1; }
  [ -z "$project" ] && { echo "Error: --project required for create" >&2; exit 1; }
  one_line "--title" "$title"; one_line "--type" "$type"; one_line "--priority" "$priority"

  local backlog; backlog=$(find_backlog "$project")
  local id; id=$(next_id "$backlog") || exit 1
  local slug; slug=$(echo "$title" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | tr -cd 'a-z0-9-' | head -c 40)
  local date; date=$(date +%Y-%m-%d)
  local file="${backlog}/pbi/PBI-${id}-${slug}.md"

  # {TITLE} va el último: un título con «{DATE}» queda literal
  lit all "{ID}" "$id" < "$TEMPLATES/pbi-template.md" \
    | lit all "{DATE}" "$date" | lit all "{DESCRIPTION}" "TBD" \
    | lit all "{TITLE}" "$title" > "$file"
  # Set type and priority
  inplace "$file" lit first "type: User Story" "type: ${type}"
  inplace "$file" lit first "priority: 3-Medium" "priority: ${priority}"

  echo "Created: PBI-${id} — ${title}"
  echo "File: ${file}"
}

cmd_list() {
  local project=""
  while [[ $# -gt 0 ]]; do
    case "$1" in --project) project="$2"; shift 2 ;; *) shift ;; esac
  done
  local backlog; backlog=$(find_backlog "$project")
  echo "| ID | Title | State | Priority | Sprint |"
  echo "|----|-------|-------|----------|--------|"
  for f in "$backlog"/pbi/PBI-*.md; do
    [ -f "$f" ] || continue
    local id title state priority sprint
    id=$(grep '^id:' "$f" | head -1 | sed 's/id: *//')
    title=$(grep '^title:' "$f" | head -1 | sed 's/title: *"//;s/"$//')
    state=$(grep '^state:' "$f" | head -1 | sed 's/state: *//')
    priority=$(grep '^priority:' "$f" | head -1 | sed 's/priority: *//')
    sprint=$(grep '^sprint:' "$f" | head -1 | sed 's/sprint: *"//;s/"$//')
    echo "| $id | $title | $state | $priority | $sprint |"
  done
}

cmd_read() {
  local pbi_id="${1:-}" project=""
  shift 2>/dev/null || true
  while [[ $# -gt 0 ]]; do
    case "$1" in --project) project="$2"; shift 2 ;; *) shift ;; esac
  done
  [ -z "$pbi_id" ] && { echo "Error: PBI ID required" >&2; exit 1; }
  local backlog; backlog=$(find_backlog "$project")
  local file; file=$(find "$backlog/pbi" -name "PBI-${pbi_id}*" 2>/dev/null | head -1)
  [ -z "$file" ] && { echo "Error: PBI-${pbi_id} not found" >&2; exit 1; }
  cat "$file"
}

cmd_update() {
  local pbi_id="" field="" value="" project=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --id) pbi_id="$2"; shift 2 ;;
      --field) field="$2"; shift 2 ;;
      --value) value="$2"; shift 2 ;;
      --project) project="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  [ -z "$pbi_id" ] || [ -z "$field" ] || [ -z "$value" ] && \
    { echo "Error: --id, --field, --value required" >&2; exit 1; }
  [[ "$field" =~ ^[a-z_][a-z0-9_]*$ ]] || \
    { echo "Error: --field must match ^[a-z_][a-z0-9_]*\$" >&2; exit 1; }
  one_line "--value" "$value"
  local backlog; backlog=$(find_backlog "$project")
  local file; file=$(find "$backlog/pbi" -name "PBI-${pbi_id}*" 2>/dev/null | head -1)
  [ -z "$file" ] && { echo "Error: PBI-${pbi_id} not found" >&2; exit 1; }
  inplace "$file" lit head "${field}:" "${field}: ${value}" || exit 1
  inplace "$file" lit head "updated:" "updated: $(date +%Y-%m-%d)" || exit 1
  echo "Updated PBI-${pbi_id}: ${field} = ${value}"
}

cmd_archive() {
  local pbi_id="" project=""
  while [[ $# -gt 0 ]]; do
    case "$1" in --id) pbi_id="$2"; shift 2 ;; --project) project="$2"; shift 2 ;; *) shift ;; esac
  done
  [ -z "$pbi_id" ] && { echo "Error: --id required" >&2; exit 1; }
  local backlog; backlog=$(find_backlog "$project")
  local file; file=$(find "$backlog/pbi" -name "PBI-${pbi_id}*" 2>/dev/null | head -1)
  [ -z "$file" ] && { echo "Error: PBI-${pbi_id} not found" >&2; exit 1; }
  mkdir -p "$backlog/archive"
  mv "$file" "$backlog/archive/"
  echo "Archived: PBI-${pbi_id} → archive/"
}

case "${1:-help}" in
  create) shift; cmd_create "$@" ;;
  list) shift; cmd_list "$@" ;;
  read) shift; cmd_read "$@" ;;
  update) shift; cmd_update "$@" ;;
  archive) shift; cmd_archive "$@" ;;
  *) echo "Usage: $0 <create|list|read|update|archive> [options]" >&2; exit 1 ;;
esac
