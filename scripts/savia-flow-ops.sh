#!/bin/bash
# savia-flow-ops.sh — CRUD operations for PBIs and assignments via branch isolation
# Sourced by savia-flow.sh — do NOT run directly.
set -euo pipefail

# Nombres de los PBI del backlog (basename: ls-tree da la ruta completa e
# incluye subdirectorios como archive/). Sin tuberias: el llamador itera en
# el shell actual.
_pbi_names() {  # _pbi_names <repo> <team> <project>
  local out f
  out=$(do_list "$1" "team/$2" "projects/$3/backlog") || return 1
  while IFS= read -r f; do
    f="${f##*/}"
    [[ "$f" =~ ^pbi-[0-9]+\.md$ ]] && printf '%s\n' "$f"
  done <<< "$out"
  return 0
}

# Busca el fichero de un PBI por su id en el shell actual (sin subshell).
_pbi_find_file() {  # _pbi_find_file <repo> <team> <project> <pbi_id>
  local f content id names
  names=$(_pbi_names "$1" "$2" "$3") || return 1
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    content=$(do_read "$1" "team/$2" "projects/$3/backlog/$f") || continue
    id=$(echo "$content" | grep "^id:" | cut -d: -f2 | xargs)
    if [ "$id" = "$4" ]; then printf '%s\n' "$f"; return 0; fi
  done <<< "$names"
  return 1
}

# Dentro de do_txn (cwd = team/<team> fresco): id = max existente + 1 y
# nunca pisa un fichero existente.
_pbi_write_new() {  # _pbi_write_new <project> <contenido con @@ID@@> <title>
  local project="$1" tpl="$2" title="$3" dir max=0 f n pbi_id filename
  dir="projects/$project/backlog"
  for f in "$dir"/pbi-*.md "$dir"/archive/pbi-*.md; do
    [ -f "$f" ] || continue
    [[ "${f##*/}" =~ ^pbi-([0-9]+)\.md$ ]] || continue
    n=$((10#${BASH_REMATCH[1]}))
    if [ "$n" -gt "$max" ]; then max=$n; fi
  done
  pbi_id=$(printf "PBI-%03d" $((max + 1)))
  filename=$(printf "pbi-%03d.md" $((max + 1)))
  if [ -e "$dir/$filename" ]; then
    log_error "$dir/$filename ya existe: no se sobrescribe" >&2; return 1
  fi
  mkdir -p "$dir"
  printf '%s\n' "${tpl//@@ID@@/$pbi_id}" > "$dir/$filename"
  log_ok "Created $pbi_id: $title"
}

# ── Create PBI ──────────────────────────────────────────────────────
do_create_pbi() {
  local project="${1:?Uso: savia-flow.sh create-pbi <project> <title> <desc> [priority] [estimate]}"
  local title="${2:?Falta title}"
  local description="${3:?Falta description}"
  local priority="${4:-medium}"
  local estimate="${5:-0}"

  local repo_dir handle team
  repo_dir=$(get_repo)
  handle=$(get_handle)
  team=$(get_team)
  validate_project "$repo_dir" "$project"


  local pbi_content="---
id: \"@@ID@@\"
title: \"${title}\"
status: \"new\"
priority: \"${priority}\"
estimate: ${estimate}
assignee: \"\"
created_by: \"${handle}\"
created_date: \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"
sprint: \"\"
tags: []
---

${description}"

  do_with_lock "$repo_dir" "team/$team" do_txn "$repo_dir" "team/$team" "[flow: pbi-create] $title" \
    _pbi_write_new "$project" "$pbi_content" "$title" \
    || { log_error "PBI NO creado (sin push confirmado a origin o destino existente)"; return 1; }
}

# ── Assign PBI ──────────────────────────────────────────────────────
do_assign() {
  local project="${1:?Uso: savia-flow.sh assign <project> <pbi_id> <handle>}"
  local pbi_id="${2:?Falta pbi_id}"
  local target_handle="${3:?Falta handle}"

  local repo_dir team
  repo_dir=$(get_repo)
  team=$(get_team)
  validate_project "$repo_dir" "$project"

  do_ensure_orphan "$repo_dir" "team/$team" "init: team/$team"
  do_ensure_orphan "$repo_dir" "user/$target_handle" "init: user/$target_handle"

  local pbi_file=""
  pbi_file=$(_pbi_find_file "$repo_dir" "$team" "$project" "$pbi_id") || pbi_file=""

  [ -n "$pbi_file" ] || { log_error "PBI $pbi_id not found"; return 1; }

  local pbi_content; pbi_content=$(do_read "$repo_dir" "team/$team" "projects/$project/backlog/$pbi_file")
  pbi_content=$(echo "$pbi_content" | sed "s/^assignee: .*/assignee: \"${target_handle}\"/")
  do_write "$repo_dir" "team/$team" "projects/$project/backlog/$pbi_file" "$pbi_content" "[flow: assign] $pbi_id → @$target_handle"

  do_write "$repo_dir" "user/$target_handle" "flow/assigned/${pbi_id}.md" "$pbi_content" "[flow: assign-copy] $pbi_id"
  log_ok "$pbi_id assigned to @$target_handle"
}

# ── Move PBI (state machine) ───────────────────────────────────────
do_move_pbi() {
  local project="${1:?Uso: savia-flow.sh move <project> <pbi_id> <status>}"
  local pbi_id="${2:?Falta pbi_id}"
  local new_status="${3:?Falta status}"

  case "$new_status" in
    new|ready|in-progress|review|done) ;;
    *) log_error "Invalid status: $new_status. Valid: new|ready|in-progress|review|done"; return 1 ;;
  esac

  local repo_dir team
  repo_dir=$(get_repo)
  team=$(get_team)
  validate_project "$repo_dir" "$project"

  local pbi_file=""
  pbi_file=$(_pbi_find_file "$repo_dir" "$team" "$project" "$pbi_id") || pbi_file=""

  [ -n "$pbi_file" ] || { log_error "PBI $pbi_id not found"; return 1; }

  local pbi_content; pbi_content=$(do_read "$repo_dir" "team/$team" "projects/$project/backlog/$pbi_file")
  pbi_content=$(echo "$pbi_content" | sed "s/^status: .*/status: \"${new_status}\"/")

  if [ "$new_status" = "done" ]; then
    # Un solo commit: git mv al archivo + contenido con el estado nuevo.
    # Escribir solo la copia dejaba el original en backlog/ con el estado viejo.
    do_with_lock "$repo_dir" "team/$team" do_txn "$repo_dir" "team/$team" "[flow: archive] $pbi_id" \
      _pbi_archive "$project" "$pbi_file" "$pbi_content" \
      || { log_error "PBI $pbi_id NO archivado"; return 1; }
    log_ok "$pbi_id moved to done (archived)"
  else
    do_write "$repo_dir" "team/$team" "projects/$project/backlog/$pbi_file" "$pbi_content" "[flow: move] $pbi_id → $new_status"
    log_ok "$pbi_id moved to $new_status"
  fi
}

# Dentro de do_txn (cwd = team/<team> fresco): archiva el PBI y reescribe su contenido.
_pbi_archive() {  # _pbi_archive <project> <file> <contenido>
  local dir="projects/$1/backlog"
  if [ -e "$dir/archive/$2" ]; then
    log_error "$dir/archive/$2 ya existe: no se sobrescribe el archivado" >&2; return 1
  fi
  _apply_move "$dir/$2" "$dir/archive/$2" || return 1
  _apply_write "$dir/archive/$2" "$3"
}

# ── Log time ────────────────────────────────────────────────────────
do_log_time() {
  local project="${1:?Uso: savia-flow.sh log-time <project> <pbi_id> <hours> <desc>}"
  local pbi_id="${2:?Falta pbi_id}"
  local hours="${3:?Falta hours}"
  local desc="${4:?Falta description}"

  local repo_dir handle
  repo_dir=$(get_repo)
  handle=$(get_handle)

  do_ensure_orphan "$repo_dir" "user/$handle" "init: user/$handle"

  local month_file="flow/timesheet/$(date +%Y-%m).md"
  local today; today=$(date +%Y-%m-%d)
  local content; content=$(do_read "$repo_dir" "user/$handle" "$month_file") || content="# Timesheet — @$handle — $(date +%Y-%m)"

  content="${content}

## $today
- pbi: \"$pbi_id\"
  hours: $hours
  project: \"$project\"
  description: \"$desc\""

  do_write "$repo_dir" "user/$handle" "$month_file" "$content" "[flow: log-time] $pbi_id: ${hours}h"
  log_ok "Logged ${hours}h on $pbi_id ($project)"
}
