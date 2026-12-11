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
check_content() {
  local content="$1"
  local violations=()
  # Here-strings, not "echo | grep -q": grep -q exits on the first match,
  # echo then dies of SIGPIPE once the content exceeds the 64 KiB pipe
  # buffer, and under pipefail the match itself read as "no match" (the
  # check failed open for any message over 64 KiB).

  # PATs and tokens
  grep -qEi 'AKIA[0-9A-Z]{16}' <<< "$content" && violations+=("AWS Access Key")
  grep -qEi 'ghp_[a-zA-Z0-9]{36}' <<< "$content" && violations+=("GitHub PAT")
  grep -qEi 'sk-[a-zA-Z0-9]{20,}' <<< "$content" && violations+=("API key (sk-)")
  grep -qE 'eyJ[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,}' <<< "$content" && violations+=("JWT token")

  # Private IPs
  grep -qE '(10\.[0-9]+\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+)' <<< "$content" \
    && violations+=("Private IP address")

  # Connection strings
  grep -qEi '(Server=.*Password=|jdbc:|mongodb\+srv://)' <<< "$content" \
    && violations+=("Connection string")

  # Private keys (actual key content, not pubkey references).
  # -e: a pattern starting with "-" would otherwise be parsed as an option
  grep -qE -e '-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----' <<< "$content" \
    && violations+=("Private key content")

  printf '%s\n' "${violations[@]+"${violations[@]}"}"
}

# ── Helper: report violations of one piece of content ──────────────
# emit_violations <label> <content>  (una línea "label: violación" por hallazgo)
emit_violations() {
  local label="$1" content="$2" vlist v
  vlist=$(check_content "$content")
  while IFS= read -r v; do
    [ -n "$v" ] && echo "$label: $v"
  done <<< "$vlist"
  return 0
}

# ── Resolve the exact revision that will be published ──────────────
# Prefers the local branch (it is what `git push origin user/<handle>`
# sends), then origin/<branch>. Prints the commit SHA; fails closed.
resolve_rev() {
  local repo_dir="$1" handle="$2" rev="${3:-}" sha
  if [ -n "$rev" ]; then
    sha=$(git -C "$repo_dir" rev-parse -q --verify "${rev}^{commit}" 2>/dev/null) || return 1
  else
    sha=$(git -C "$repo_dir" rev-parse -q --verify "refs/heads/user/${handle}^{commit}" 2>/dev/null) \
      || sha=$(git -C "$repo_dir" rev-parse -q --verify "refs/remotes/origin/user/${handle}^{commit}" 2>/dev/null) \
      || return 1
  fi
  printf '%s\n' "$sha"
}

# ── Scan the whole versioned tree of a revision ────────────────────
# Every file of the tree (inbox/read, outbox, flow, private, documents...),
# not a fixed list of directories; an unreadable blob is a violation.
scan_rev_tree() {
  local repo_dir="$1" sha="$2" path content
  while IFS= read -r -d '' path; do
    if ! content=$(git -C "$repo_dir" cat-file blob "${sha}:${path}" 2>/dev/null); then
      echo "Unreadable: $path: no se pudo leer el contenido"
      continue
    fi
    [ -z "$content" ] && continue
    emit_violations "File $path" "$content"
  done < <(git -C "$repo_dir" ls-tree -r -z --name-only "$sha")
}

# ── Scan lines added by commits that are not on origin yet ─────────
# A secret added and removed again before publishing still travels in history.
scan_unpublished_history() {
  local repo_dir="$1" handle="$2" sha="$3" range added
  if git -C "$repo_dir" rev-parse -q --verify "refs/remotes/origin/user/${handle}" >/dev/null 2>&1; then
    range="refs/remotes/origin/user/${handle}..${sha}"
  else
    range="$sha"
  fi
  added=$(git -C "$repo_dir" log -p --format= "$range" 2>/dev/null | grep '^+' | grep -v '^+++' || true)
  [ -n "$added" ] && emit_violations "History" "$added"
  return 0
}

# ── Scan staged files and user branch content ──────────────────────
do_scan() {
  local repo_dir="${1:?Uso: privacy-check-company.sh <repo_dir> <handle> [rev]}"
  local handle="${2:-}" rev="${3:-}"
  [ ! -d "$repo_dir/.git" ] && { log_error "Not a git repo: $repo_dir"; return 1; }
  [ -z "$handle" ] && { log_error "Handle required"; return 1; }

  local sha
  sha=$(resolve_rev "$repo_dir" "$handle" "$rev") \
    || { log_error "No se encuentra user/$handle (local ni origin): no se puede verificar, se bloquea"; return 1; }

  log_info "Scanning user/$handle @ ${sha:0:12} (whole tree + unpublished history)..."

  # Staged changes only matter when the checkout is on a pushable branch.
  # Messaging writes through temporary worktrees, so the clone normally
  # stays on main: then only the branch contents below are scanned.
  local current_branch
  current_branch=$(git -C "$repo_dir" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
  local all_violations=() staged_diff="" added_lines v
  if [ "$current_branch" = "user/$handle" ] || [ "$current_branch" = "exchange" ]; then
    staged_diff=$(git -C "$repo_dir" diff --cached 2>/dev/null || true)
  fi
  if [ -n "$staged_diff" ]; then
    added_lines=$(echo "$staged_diff" | grep '^+' | grep -v '^\+\+\+' || true)
    [ -n "$added_lines" ] && while IFS= read -r v; do
      [ -n "$v" ] && all_violations+=("$v")
    done < <(emit_violations "Staged" "$added_lines")
  fi

  while IFS= read -r v; do
    [ -n "$v" ] && all_violations+=("$v")
  done < <(scan_rev_tree "$repo_dir" "$sha")
  while IFS= read -r v; do
    [ -n "$v" ] && all_violations+=("$v")
  done < <(scan_unpublished_history "$repo_dir" "$handle" "$sha")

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
      vlist=$(check_content "$content")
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
      echo "Uso: bash scripts/privacy-check-company.sh <repo_dir> <handle> [rev]"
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
