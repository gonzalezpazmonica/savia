#!/bin/bash
# privacy-check-company.sh — Privacy filter for company repo content
# Uso: bash scripts/privacy-check-company.sh <repo_dir> <handle>
#      bash scripts/privacy-check-company.sh --stdin   (scan one message)
#
# Scans company repo content before push for secrets and private data.
# Reuses validate_privacy() patterns from contribute.sh.

set -euo pipefail

# ── Constantes ──────────────────────────────────────────────────────
WORKSPACE_DIR="${PM_WORKSPACE_ROOT:-$HOME/claude}"

# ── Colores ─────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; NC='\033[0m'
log_info()  { echo -e "${BLUE}ℹ${NC}  $1"; }
log_ok()    { echo -e "${GREEN}✅${NC} $1"; }
log_warn()  { echo -e "${YELLOW}⚠️${NC}  $1"; }
log_error() { echo -e "${RED}❌${NC} $1"; }

# ── Privacy validation (reuse patterns from contribute.sh) ─────────
# _m <etiqueta> <opciones grep…> <patrón>: tres resultados distintos.
#   0 coincide → violación · 1 sin coincidencias → nada · otro (p. ej. 2) →
#   error del motor: NO es «sin coincidencias». Marca err para que
#   check_content termine con error y el llamador bloquee (fail-closed).
# Usa content, violations y err de check_content (ámbito dinámico).
_m() {
  local label="$1" rc=0; shift
  grep -q "$@" <<< "$content" || rc=$?
  case "$rc" in
    0) violations+=("$label") ;;
    1) ;;
    *) err=1 ;;
  esac
}

# Imprime una violación por línea. Devuelve 0 si el análisis fue completo y 1
# si el motor de detección falló: en ese caso la salida no es fiable.
check_content() {
  local content="$1" err=0
  local violations=()
  # Here-strings, not "echo | grep -q": grep -q exits on the first match,
  # echo then dies of SIGPIPE once the content exceeds the 64 KiB pipe
  # buffer, and under pipefail the match itself read as "no match" (the
  # check failed open for any message over 64 KiB).

  # PATs and tokens
  _m "AWS Access Key" -Ei 'AKIA[0-9A-Z]{16}'
  _m "GitHub PAT" -Ei 'ghp_[a-zA-Z0-9]{36}'
  _m "API key (sk-)" -Ei 'sk-[a-zA-Z0-9]{20,}'
  _m "JWT token" -E 'eyJ[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,}'

  # Private IPs
  _m "Private IP address" -E '(10\.[0-9]+\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+)'

  # Connection strings
  _m "Connection string" -Ei '(Server=.*Password=|jdbc:|mongodb\+srv://)'

  # Private keys (actual key content, not pubkey references).
  # -e: a pattern starting with "-" would otherwise be parsed as an option
  _m "Private key content" -E -e '-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----'

  printf '%s\n' "${violations[@]+"${violations[@]}"}"
  return "$err"
}

# ── Helper: scan branch directory ──────────────────────────────────
# Con <tip> (SHA) lee ese commit exacto; sin él, usa la capa savia-branch.sh.
# Un fallo al leer o al analizar NO es «limpio»: se informa como violación.
scan_branch_dir() {
  local repo_dir="$1" handle="$2" bdir="$3" label="$4" tip="${5:-}" savia_script
  savia_script="$(dirname "$0")/savia-branch.sh"
  local items file content vlist
  if [ -n "$tip" ]; then
    items=$(git -C "$repo_dir" ls-tree --name-only "$tip" -- "$bdir/" 2>/dev/null) \
      || { echo "$label $bdir: cannot list the branch contents"; return 0; }
  else
    [ ! -f "$savia_script" ] && return 0
    items=$(bash "$savia_script" list "$repo_dir" "user/$handle" "$bdir" 2>/dev/null) \
      || { echo "$label $bdir: cannot list the branch contents (not verified)"; return 0; }
  fi
  while IFS= read -r file; do
    [ -z "$file" ] && continue
    file=$(basename "$file")   # list returns paths relative to the branch root
    if [ -n "$tip" ]; then
      content=$(git -C "$repo_dir" show "$tip:$bdir/$file" 2>/dev/null) \
        || { echo "$label $file: unreadable (not verified)"; continue; }
    else
      content=$(bash "$savia_script" read "$repo_dir" "user/$handle" "$bdir/$file" 2>/dev/null || echo "")
    fi
    [ -z "$content" ] && continue
    vlist=$(check_content "$content") \
      || { echo "$label $file: privacy engine error (not verified)"; continue; }
    while IFS= read -r v; do
      [ -n "$v" ] && echo "$label $file: $v"
    done <<< "$vlist"
  done <<< "$items"
}

# ── Scan exactly what is about to be published ──────────────────────
# Todas las líneas añadidas por los commits que origin/user/<handle> aún no
# tiene (o toda la historia si la rama no existe en el remoto), commit a
# commit: un secreto añadido y borrado después viajaría igualmente.
scan_pending() {
  local repo_dir="$1" handle="$2" tip="$3" base="" out added vlist v
  if git -C "$repo_dir" rev-parse -q --verify "refs/remotes/origin/user/$handle^{commit}" >/dev/null; then
    base="refs/remotes/origin/user/$handle"
  fi
  out=$(git -C "$repo_dir" log -p -m --no-color -U0 --format= "${base:+$base..}$tip" -- 2>/dev/null) \
    || { echo "Pending: cannot read the commits to publish"; return 0; }
  added=$(printf '%s\n' "$out" | awk '/^\+\+\+/{next} /^\+/{print}')
  [ -z "$added" ] && return 0
  vlist=$(check_content "$added") \
    || { echo "Pending: privacy engine error (not verified)"; return 0; }
  while IFS= read -r v; do
    [ -n "$v" ] && echo "Pending: $v"
  done <<< "$vlist"
}

# ── Scan staged files and user branch content ──────────────────────
# Uso: do_scan <repo_dir> <handle> [sha]  — con sha, analiza ese commit y
# lo pendiente de publicar; quien publica debe empujar ESE sha.
do_scan() {
  local repo_dir="${1:?Uso: privacy-check-company.sh <repo_dir> [handle] [sha]}"
  local handle="${2:-}" tip="${3:-}"
  [ ! -d "$repo_dir/.git" ] && { log_error "Not a git repo: $repo_dir"; return 1; }
  [ -z "$handle" ] && { log_error "Handle required"; return 1; }

  log_info "Scanning user branch and staged changes..."

  # Commit analizado: el indicado, o la rama local; sin ella, la remota.
  if [ -z "$tip" ]; then
    tip=$(git -C "$repo_dir" rev-parse -q --verify "refs/heads/user/$handle^{commit}" 2>/dev/null \
      || git -C "$repo_dir" rev-parse -q --verify "refs/remotes/origin/user/$handle^{commit}" 2>/dev/null \
      || true)
  fi

  # Staged changes only matter when the checkout is on a pushable branch.
  # Messaging writes through temporary worktrees, so the clone normally
  # stays on main: then only the branch contents below are scanned.
  local current_branch
  current_branch=$(git -C "$repo_dir" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
  local all_violations=()
  local staged_diff="" vlist v
  if [ "$current_branch" = "user/$handle" ] || [ "$current_branch" = "exchange" ]; then
    staged_diff=$(git -C "$repo_dir" diff --cached 2>/dev/null || true)
  fi
  if [ -n "$staged_diff" ]; then
    local added_lines
    added_lines=$(printf '%s\n' "$staged_diff" | awk '/^\+\+\+/{next} /^\+/{print}')
    if [ -n "$added_lines" ]; then
      vlist=$(check_content "$added_lines") \
        || all_violations+=("Staged: privacy engine error (not verified)")
      while IFS= read -r v; do
        [ -n "$v" ] && all_violations+=("Staged: $v")
      done <<< "$vlist"
    fi
  fi

  # Scan user branch directories and the commits pending publication
  if [ -n "$tip" ]; then
    while IFS= read -r v; do
      [ -n "$v" ] && all_violations+=("$v")
    done < <(scan_pending "$repo_dir" "$handle" "$tip")
  fi
  while IFS= read -r v; do
    [ -n "$v" ] && all_violations+=("$v")
  done < <(scan_branch_dir "$repo_dir" "$handle" "inbox/unread" "Message" "$tip")
  while IFS= read -r v; do
    [ -n "$v" ] && all_violations+=("$v")
  done < <(scan_branch_dir "$repo_dir" "$handle" "documents" "Document" "$tip")

  # Report violations
  if [ ${#all_violations[@]} -gt 0 ]; then
    log_error "Privacy check FAILED — ${#all_violations[@]} violation(s):"
    for v in "${all_violations[@]}"; do
      echo -e "  ${RED}•${NC} $v"
    done
    return 1
  fi

  log_ok "Privacy check PASSED"
  return 0
}

# ── Main ────────────────────────────────────────────────────────────
main() {
  local cmd="${1:-help}"

  case "$cmd" in
    --stdin)
      local content vlist
      content=$(cat)
      vlist=$(check_content "$content") || {
        log_error "Privacy check could not run (detection engine error): blocked"
        return 1
      }
      if [ -n "$vlist" ]; then
        log_error "Privacy check FAILED:"
        while IFS= read -r v; do echo -e "  ${RED}•${NC} $v"; done <<< "$vlist"
        return 1
      fi
      return 0
      ;;
    help|--help|-h)
      echo "privacy-check-company.sh — Privacy filter for company repo"
      echo ""
      echo "Uso: bash scripts/privacy-check-company.sh <repo_dir> <handle>"
      echo "     bash scripts/privacy-check-company.sh --stdin < message.md"
      echo ""
      echo "Scans staged changes and personal folders for secrets/private data."
      echo "Returns exit code 0 (PASS) or 1 (FAIL)."
      ;;
    *)
      do_scan "$@" ;;
  esac
}

main "$@"
