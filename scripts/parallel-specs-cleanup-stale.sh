#!/usr/bin/env bash
# parallel-specs-cleanup-stale.sh — SE-074 Slice 3 — stale worktree cleanup
#
# Detects and (with explicit --confirm) removes parallel-specs worktrees that
# have been idle longer than SPEC_CLEANUP_THRESHOLD_HOURS. Default mode is
# list-only; the destructive path requires --confirm AND passes a battery of
# safety checks before touching anything.
#
# Hard safety boundaries (autonomous-safety.md):
#   - NEVER touches a worktree with uncommitted changes
#   - NEVER touches a worktree with commits not present in main / upstream
#   - NEVER touches a worktree with a `.do-not-clean` sentinel
#   - NEVER touches paths outside WORKTREES_DIR (path traversal guard)
#   - NEVER deletes a remote branch — local only
#   - REFUSES thresholds < 1h (foot-gun guard)
#   - List-mode is the default; prune requires --confirm
#
# Subcommands:
#   list                List stale candidates (read-only, default; cron-safe)
#   prune --confirm     Remove stale worktrees (idempotent on missing)
#   --threshold-hours N (default 24, env SPEC_CLEANUP_THRESHOLD_HOURS)
#   --dry-run           Alias of list
#
# Reference: SE-074 Slice 3 (docs/propuestas/SE-074-parallel-spec-execution.md)
# Reference: docs/rules/domain/parallel-spec-execution.md
# Reference: docs/rules/domain/autonomous-safety.md

set -uo pipefail

ROOT="${PROJECT_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
WORKTREES_DIR="${WORKTREES_DIR:-${ROOT}/.claude/worktrees}"
THRESHOLD_HOURS="${SPEC_CLEANUP_THRESHOLD_HOURS:-24}"
DB_SANDBOX="${ROOT}/scripts/parallel-specs-db-sandbox.sh"
MAIN_BRANCH="${MAIN_BRANCH:-main}"

CONFIRM=0
MODE="list"

usage() {
  cat <<USG
Usage: parallel-specs-cleanup-stale.sh <list|prune> [--confirm] [--threshold-hours N] [--dry-run]

Subcommands:
  list                List stale candidates (default, read-only, cron-safe)
  prune               Remove stale worktrees (idempotent); requires --confirm
  --threshold-hours N Override SPEC_CLEANUP_THRESHOLD_HOURS (default ${THRESHOLD_HOURS})
  --dry-run           Force list mode regardless of subcommand

Env:
  SPEC_CLEANUP_THRESHOLD_HOURS  default ${THRESHOLD_HOURS}
  WORKTREES_DIR                 default ${WORKTREES_DIR}
  MAIN_BRANCH                   default ${MAIN_BRANCH}
USG
}

die() { echo "ERROR: $*" >&2; exit "${2:-2}"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    list)               MODE="list"; shift ;;
    prune)              MODE="prune"; shift ;;
    --confirm)          CONFIRM=1; shift ;;
    --dry-run)          MODE="list"; shift ;;
    --threshold-hours)  THRESHOLD_HOURS="${2:-}"; shift 2 ;;
    --help|-h|help)     usage; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# Min threshold guard (foot-gun)
if ! [[ "$THRESHOLD_HOURS" =~ ^[0-9]+$ ]] || [[ "$THRESHOLD_HOURS" -lt 1 ]]; then
  die "threshold-hours must be an integer ≥ 1 (got: ${THRESHOLD_HOURS})" 2
fi

[[ -d "${WORKTREES_DIR}" ]] || { echo "no worktrees directory: ${WORKTREES_DIR}"; exit 0; }

# Convert hours → seconds for find -mmin equivalent
threshold_minutes=$((THRESHOLD_HOURS * 60))

# ── Per-worktree analysis ─────────────────────────────────────────────────────

# Returns 0 if the worktree is safe to remove. Sets REASON for logging.
REASON=""
GIT_FAILED=0

# A query git could not answer says nothing about the work in the tree.
git_failed() {
  REASON="$1 failed; cannot verify there is no pending work"
  GIT_FAILED=1
}

is_safe_to_remove() {
  local wt="$1"
  REASON=""
  GIT_FAILED=0

  # Path traversal guard: must be inside WORKTREES_DIR. Symlinks are refused
  # and the canonical path is checked against the canonical root, so a link
  # inside WORKTREES_DIR cannot point the removal at a worktree outside it.
  local wt_real root_real
  if [[ -L "${wt}" ]]; then
    REASON="path outside WORKTREES_DIR (symlink refused)"; return 1
  fi
  wt_real=$(realpath -e -- "${wt}" 2>/dev/null) || { REASON="path outside WORKTREES_DIR (unresolvable)"; return 1; }
  root_real=$(realpath -e -- "${WORKTREES_DIR}" 2>/dev/null) || { REASON="path outside WORKTREES_DIR (root unresolvable)"; return 1; }
  case "${wt_real}" in
    "${root_real}"/*) ;;
    *) REASON="path outside WORKTREES_DIR"; return 1 ;;
  esac

  # Sentinel
  if [[ -f "${wt}/.do-not-clean" ]]; then
    REASON=".do-not-clean sentinel present"; return 1
  fi

  # Active worker pidfile
  # (kept in the worktree's git dir, written by the orchestrator)
  local gitdir pidfile
  if ! gitdir=$(git -C "${wt}" rev-parse --absolute-git-dir 2>/dev/null); then
    git_failed "git rev-parse --absolute-git-dir"; return 1
  fi
  pidfile="${gitdir}/parallel-spec-running.pid"
  if [[ -f "$pidfile" ]]; then
    local pid; pid=$(cat "$pidfile" 2>/dev/null || echo "")
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      REASON="active worker pid=${pid}"; return 1
    fi
  fi

  # Any live process whose cwd is inside the worktree (pidfile is optional
  # and may be absent; the process table is the source of truth).
  # Fail-closed: without a process table (e.g. macOS has no /proc) we cannot
  # prove the worktree is idle, so it is never removed.
  local proc_dir="${PARALLEL_PROC_DIR:-/proc}"
  if [[ ! -d "${proc_dir}/self" ]]; then
    REASON="process table unavailable (${proc_dir}); cannot prove worktree idle"; return 1
  fi
  local pcwd pdir
  for pdir in "${proc_dir}"/[0-9]*; do
    pcwd=$(readlink "${pdir}/cwd" 2>/dev/null || true)
    case "${pcwd}" in
      "${wt_real}"|"${wt_real}"/*) REASON="active process pid=${pdir##*/} in worktree"; return 1 ;;
    esac
  done

  # Uncommitted changes
  local dirty
  if ! dirty=$(git -C "${wt}" status --porcelain 2>/dev/null); then
    git_failed "git status"; return 1
  fi
  if [[ -n "$dirty" ]]; then
    REASON="uncommitted changes"; return 1
  fi

  # Commits ahead of main (work that would be lost)
  local ahead
  if ! ahead=$(git -C "${wt}" log -n 1 --oneline "${MAIN_BRANCH}..HEAD" 2>/dev/null); then
    git_failed "git log ${MAIN_BRANCH}..HEAD"; return 1
  fi
  if [[ -n "$ahead" ]]; then
    # Worktree has unmerged commits — only OK if they exist on a remote branch
    local upstream
    upstream=$(git -C "${wt}" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || echo "")
    if [[ -z "$upstream" ]]; then
      REASON="commits ahead of ${MAIN_BRANCH} with no upstream"; return 1
    fi
    local unpushed
    if ! unpushed=$(git -C "${wt}" log -n 1 --oneline "${upstream}..HEAD" 2>/dev/null); then
      git_failed "git log ${upstream}..HEAD"; return 1
    fi
    if [[ -n "$unpushed" ]]; then
      REASON="commits not pushed to ${upstream}"; return 1
    fi
  fi

  # Age check
  local mtime
  mtime=$(stat -c %Y "${wt}" 2>/dev/null || stat -f %m "${wt}" 2>/dev/null || echo 0)
  local now; now=$(date +%s)
  local age_minutes=$(( (now - mtime) / 60 ))
  if [[ "$age_minutes" -lt "$threshold_minutes" ]]; then
    REASON="age=${age_minutes}m below threshold ${threshold_minutes}m"; return 1
  fi

  return 0
}

# Detect the branch a worktree points at (for safe deletion)
worktree_branch() {
  local wt="$1"
  git -C "${wt}" symbolic-ref --short HEAD 2>/dev/null || echo ""
}

# ── Main ──────────────────────────────────────────────────────────────────────

if [[ "$MODE" == "prune" && "$CONFIRM" -ne 1 ]]; then
  echo "prune requested without --confirm — running list mode instead"
  MODE="list"
fi

stale_count=0
removed_count=0
skipped_count=0

for wt in "${WORKTREES_DIR}"/*/; do
  [[ -d "${wt%/}" ]] || continue
  wt="${wt%/}"
  if is_safe_to_remove "$wt"; then
    stale_count=$((stale_count + 1))
    if [[ "$MODE" == "prune" ]]; then
      # Re-validate right before the destructive step (state may have
      # changed since the first check), and remove by canonical path.
      if ! is_safe_to_remove "$wt"; then
        echo "  SKIP (changed since check: ${REASON}): $wt"
        skipped_count=$((skipped_count + 1))
        continue
      fi
      wt_canon=$(realpath -e -- "$wt")
      branch=$(worktree_branch "$wt_canon")
      # Run worktree remove (handles git metadata)
      if git -C "${ROOT}" worktree remove --force "$wt_canon" >/dev/null 2>&1; then
        # Best-effort: drop the DB sandbox
        if [[ -x "${DB_SANDBOX}" ]]; then
          bash "${DB_SANDBOX}" destroy "$(basename "$wt")" >/dev/null 2>&1 || true
        fi
        # Branch deletion is gated on prefix + no upstream commits ahead
        if [[ -n "$branch" ]] && [[ "$branch" =~ ^(agent/|spec-) ]]; then
          git -C "${ROOT}" branch -D "$branch" >/dev/null 2>&1 || true
        fi
        echo "  removed: $wt"
        removed_count=$((removed_count + 1))
      else
        echo "  SKIP (git refused): $wt"
        skipped_count=$((skipped_count + 1))
      fi
    else
      echo "  stale: $wt"
    fi
  else
    if [[ "$MODE" == "list" ]]; then
      echo "  keep: $wt — ${REASON}"
    elif [[ "$GIT_FAILED" -eq 1 ]]; then
      echo "  SKIP (${REASON}): $wt"
      skipped_count=$((skipped_count + 1))
    fi
  fi
done

echo ""
case "$MODE" in
  list)  echo "summary: ${stale_count} stale candidate(s); pass 'prune --confirm' to remove" ;;
  prune) echo "summary: ${removed_count} removed, ${skipped_count} skipped" ;;
esac
