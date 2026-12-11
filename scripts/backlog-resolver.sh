#!/usr/bin/env bash
# backlog-resolver.sh — Resolve backlog data source (local-first, API fallback)
# Sourced by commands that need backlog data. Provides functions to read PBIs,
# sprint info, and board status from local backlog or Azure DevOps.
# Usage: source scripts/backlog-resolver.sh
# ─────────────────────────────────────────────────────────────────
set -uo pipefail

RESOLVER_ROOT="${RESOLVER_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# ── Detect backlog source ──
# El proyecto es un slug (sin «/», sin «..») y la ruta canónica del backlog
# debe quedar bajo ROOT/projects. Devuelve 1 con el error en stderr si no.
resolve_backlog_path() {
  local project="${1:-}"
  local path=""
  if [ -n "$project" ]; then
    if [[ ! "$project" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ || "$project" == *..* ]]; then
      echo "Error: invalid project name: $project" >&2; return 1
    fi
    path="${RESOLVER_ROOT}/projects/${project}/backlog"
    # Sin realpath -m (no existe en BSD): el slug ya no lleva «/» ni «..», así que
    # solo un symlink puede escapar; se resuelve con cd -P lo que exista.
    local base pdir real
    base=$(cd -P "${RESOLVER_ROOT}/projects" 2>/dev/null && pwd -P) || \
      { echo "Error: projects/ not found" >&2; return 1; }
    pdir="${RESOLVER_ROOT}/projects/${project}"
    if [ -e "$pdir" ] || [ -L "$pdir" ]; then
      real=$(cd -P "$pdir" 2>/dev/null && pwd -P) || \
        { echo "Error: project escapes projects/: $project" >&2; return 1; }
      [ "$real" = "$base/$project" ] || \
        { echo "Error: project escapes projects/: $project" >&2; return 1; }
    fi
    if [ -e "$path" ] || [ -L "$path" ]; then
      real=$(cd -P "$path" 2>/dev/null && pwd -P) || \
        { echo "Error: project escapes projects/: $project" >&2; return 1; }
      [ "$real" = "$base/$project/backlog" ] || \
        { echo "Error: project escapes projects/: $project" >&2; return 1; }
    fi
  else
    for p in "${RESOLVER_ROOT}"/projects/*/backlog; do
      [ -d "$p" ] && path="$p" && break
    done
  fi
  echo "$path"
}

has_local_backlog() {
  local path; path=$(resolve_backlog_path "${1:-}") || return 1
  [ -d "$path" ] && [ -f "$path/_config.yaml" ]
}

# ── Get current sprint ID ──
get_current_sprint() {
  local project="${1:-}"
  local backlog; backlog=$(resolve_backlog_path "$project") || return 1
  if [ -f "$backlog/_current-sprint.md" ]; then
    cat "$backlog/_current-sprint.md" | tr -d '[:space:]'
  else
    date +%Y-S%V
  fi
}

# ── Count PBIs by state ──
# Comparación literal del valor de «state:». «sin coincidencias» (grep 1) es 0;
# cualquier otro fallo de grep se propaga.
count_by_state() {
  local project="${1:-}" state="${2:-}"
  local backlog; backlog=$(resolve_backlog_path "$project") || return 1
  [ ! -d "$backlog/pbi" ] && echo "0" && return
  local n=0 f line rc value
  for f in "$backlog"/pbi/PBI-*.md; do
    [ -f "$f" ] || continue
    if [ -z "$state" ]; then n=$((n + 1)); continue; fi
    line=$(grep -m1 -e '^state:' -- "$f"); rc=$?
    if [ "$rc" -gt 1 ]; then echo "Error: grep failed on $f (rc=$rc)" >&2; return 1; fi
    [ "$rc" -eq 0 ] || continue
    value="${line#state:}"
    value="${value#"${value%%[![:space:]]*}"}"; value="${value%"${value##*[![:space:]]}"}"
    [ "$value" = "$state" ] && n=$((n + 1))
  done
  echo "$n"
}

# ── Board summary (PBIs grouped by state) ──
board_summary() {
  local project="${1:-}"
  local backlog; backlog=$(resolve_backlog_path "$project") || return 1
  [ ! -d "$backlog/pbi" ] && echo "No backlog found" && return
  local new active resolved closed
  new=$(count_by_state "$project" "New") || return 1
  active=$(count_by_state "$project" "Active") || return 1
  resolved=$(count_by_state "$project" "Resolved") || return 1
  closed=$(count_by_state "$project" "Closed") || return 1
  echo "New: $new | Active: $active | Resolved: $resolved | Closed: $closed"
}

# ── Sprint items (PBIs assigned to current sprint) ──
sprint_items() {
  local project="${1:-}"
  local sprint; sprint=$(get_current_sprint "$project")
  local backlog; backlog=$(resolve_backlog_path "$project") || return 1
  [ ! -d "$backlog/pbi" ] && return
  echo "| ID | Title | State | Assigned | SP |"
  echo "|----|-------|-------|----------|----|"
  for f in "$backlog"/pbi/PBI-*.md; do
    [ -f "$f" ] || continue
    local s; s=$(grep '^sprint:' "$f" 2>/dev/null | sed 's/sprint: *"//;s/"$//' | tr -d '[:space:]')
    [ "$s" != "$sprint" ] && continue
    local id title state assigned sp
    id=$(grep '^id:' "$f" | head -1 | sed 's/id: *//')
    title=$(grep '^title:' "$f" | head -1 | sed 's/title: *"//;s/"$//')
    state=$(grep '^state:' "$f" | head -1 | sed 's/state: *//')
    assigned=$(grep '^assigned_to:' "$f" | head -1 | sed 's/assigned_to: *"//;s/"$//')
    sp=$(grep '^estimation_sp:' "$f" | head -1 | sed 's/estimation_sp: *//')
    echo "| $id | $title | $state | ${assigned:-—} | ${sp:-0} |"
  done
}

# ── Data source indicator ──
data_source() {
  local project="${1:-}"
  if has_local_backlog "$project"; then
    echo "local"
  elif [ -n "${AZURE_DEVOPS_ORG_URL:-}" ]; then
    echo "azure-devops"
  else
    echo "none"
  fi
}
