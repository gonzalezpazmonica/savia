#!/usr/bin/env bash
# resolve-pr-conflicts.sh — auto-resolver for the recurring conflicts that
# appear on open PRs whenever main advances. Patterns observed:
#   - CHANGELOG.md: each PR adds a new version at the top + a link line
#     at the end. When main merges a peer PR, both claim the top slot.
#   - Derived paths (SE-501, scripts/derived-paths.txt: signature, generated
#     .scm/, rules INDEX.md and manifest): no longer versioned on main. A
#     branch from before the cut conflicts on them; they are removed from
#     the index (generated locally with scripts/derived.sh ensure).
#
# Strategy:
#   1. `git merge origin/main --no-edit` to surface conflicts.
#   2. CHANGELOG: take theirs (main) for the header+older entries, then
#      re-prepend our new entry from HEAD, dedupe link lines.
#   3. Derived paths: removed from the index. No regeneration, no re-sign.
#   4. Commit merge, push.
#
# Usage:
#   resolve-pr-conflicts.sh [--branch BRANCH] [--dry-run] [--no-push]
#
# Environment:
#   RESOLVE_REPO_ROOT override (defaults to `git rev-parse --show-toplevel`)
#
# Ref: SPEC-SE-012-like signal/noise. Reply to "merging one PR breaks all others" pain.
# Safety: `set -uo pipefail`. Aborts cleanly on unknown conflicts.

set -uo pipefail

REPO_ROOT="${RESOLVE_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
cd "$REPO_ROOT"

# SE-501: lista D (scripts/derived-paths.txt) y derived.sh SOLO junto al código de este script, nunca
# del checkout de la rama que se resuelve: esa rama no está revisada y el job tiene escritura. Quien lo
# ejecute desde una copia (auto-rebase-open-prs.yml, resolve-all-open-prs.sh) copia los tres ficheros en
# <dir>/scripts/. Sin lista, nada es D: cualquier conflicto ahí es «inesperado» (fail-closed: exit 3).
D_LOADED=0
_self_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -f "$_self_root/scripts/derived.sh" ]]; then
  # shellcheck source=derived.sh
  source "$_self_root/scripts/derived.sh" && derived_paths_load "$_self_root" && D_LOADED=1
fi
is_d() { (( D_LOADED )) && is_derived_path "$1"; }

BRANCH=""
DRY_RUN=0
NO_PUSH=0

usage() {
  cat <<EOF
Usage: $0 [--branch BRANCH] [--dry-run] [--no-push]

  --branch BRANCH   Target branch to rebase (default: current branch).
  --dry-run         Show what would be done without modifying.
  --no-push         Resolve + commit locally, skip git push.

Auto-resolves CHANGELOG.md and derived-path conflicts (SE-501: removed
from the index, never re-signed) when merging origin/main into a PR branch. Fails cleanly on
unexpected conflicts in OTHER files (human intervention required).
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --branch) BRANCH="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --no-push) NO_PUSH=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown arg '$1'" >&2; usage; exit 2 ;;
  esac
done

CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD)
[[ -z "$BRANCH" ]] && BRANCH="$CURRENT_BRANCH"

if [[ "$BRANCH" == "main" || "$BRANCH" == "master" ]]; then
  echo "ERROR: refusing to rebase main/master" >&2
  exit 2
fi

echo "resolve-pr-conflicts: target branch = $BRANCH"

if [[ "$CURRENT_BRANCH" != "$BRANCH" ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "  [dry-run] would: git checkout $BRANCH"
  else
    git checkout "$BRANCH" --quiet || exit 2
  fi
fi

# Ensure we have latest main.
git fetch origin main --quiet

# Attempt merge; expected to produce conflicts on CHANGELOG+signature.
if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "  [dry-run] would: git merge origin/main --no-edit"
  exit 0
fi

head_before=$(git rev-parse HEAD)
merge_output=$(git merge origin/main --no-edit 2>&1)
merge_status=$?
head_after=$(git rev-parse HEAD)

CLEAN_MERGE=0

if [[ "$merge_status" -eq 0 ]]; then
  if [[ "$head_before" == "$head_after" ]]; then
    echo "resolve-pr-conflicts: already in sync with main (no merge needed)"
    exit 0
  fi
  echo "resolve-pr-conflicts: merged cleanly (no conflicts) — will re-sign + push"
  CLEAN_MERGE=1
  conflicted=""
else
  # Check which files are in conflict.
  conflicted=$(git diff --name-only --diff-filter=U)
  echo "resolve-pr-conflicts: conflicts in:"
  echo "$conflicted" | sed 's/^/  - /'
fi

if [[ "$CLEAN_MERGE" -eq 0 ]]; then
  # Validate that ONLY expected files are conflicted.
  unexpected=""
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    # SE-501: además de CHANGELOG.md, solo son esperables los derivados (D), que ya no se versionan.
    if [[ "$f" == CHANGELOG.md ]] || is_d "$f"; then continue; fi
    unexpected+="$f"$'\n'
  done <<< "$conflicted"

  if [[ -n "$unexpected" ]]; then
    echo ""
    echo "ERROR: unexpected conflict files require human review:" >&2
    echo "$unexpected" | sed 's/^/  - /' >&2
    echo "" >&2
    echo "Aborting merge. Use 'git merge --abort' to reset." >&2
    exit 3
  fi
fi

# ── CHANGELOG.md resolution ────────────────────────────────────────────────

if echo "$conflicted" | grep -q '^CHANGELOG.md$'; then
  echo "  resolving CHANGELOG.md..."

  # Strategy:
  # 1. Extract OURS version entry (the new section added in this PR).
  # 2. Take THEIRS (main) as base.
  # 3. Prepend OURS entry to the top (after the header preamble).
  # 4. Merge link tables: append OURS link lines that don't exist in THEIRS.

  # Directorio propio por invocación: con /tmp fijo, resoluciones en paralelo se pisaban el CHANGELOG.
  # L13: el temporal se borra con safe_rm_rf (contención al ejecutarse). auto-rebase-open-prs.yml
  # copia scripts/lib/path-contain.sh junto a este script; sin la librería no se sigue (falla
  # cerrado), y se comprueba antes de crear el temporal para no dejarlo huérfano.
  # safe_rm_rf delega en scripts/lib/safe_rmtree.py: sin él no borraría el temporal, así que
  # también se exige (la copia del workflow debe llevar los dos ficheros).
  for _lib in path-contain.sh safe_rmtree.py; do
    if [[ ! -f "$_self_root/scripts/lib/$_lib" ]]; then
      echo "  ERROR: falta scripts/lib/$_lib; no se puede contener el temporal" >&2
      git merge --abort; exit 3
    fi
  done
  # shellcheck source=lib/path-contain.sh
  source "$_self_root/scripts/lib/path-contain.sh"
  tmpd=$(mktemp -d) || { echo "  ERROR: mktemp -d failed" >&2; git merge --abort; exit 3; }
  if ! require_contained "${TMPDIR:-/tmp}" "$tmpd"; then
    echo "  ERROR: temporal fuera de ${TMPDIR:-/tmp}: $tmpd" >&2; git merge --abort; exit 3
  fi
  trap 'safe_rm_rf "${TMPDIR:-/tmp}" "$tmpd"' EXIT

  # Save OURS and THEIRS versions.
  git show ":2:CHANGELOG.md" > "$tmpd/ours.md"
  git show ":3:CHANGELOG.md" > "$tmpd/theirs.md"

  # Find OURS top version entry.
  ours_top_line=$(grep -nE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$tmpd/ours.md" | head -1 | cut -d: -f1)
  ours_next_line=$(grep -nE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$tmpd/ours.md" | sed -n '2p' | cut -d: -f1)

  if [[ ! "$ours_top_line" =~ ^[0-9]+$ ]] || [[ ! "$ours_next_line" =~ ^[0-9]+$ ]]; then
    echo "  ERROR: cannot parse OURS CHANGELOG structure" >&2
    git merge --abort
    exit 3
  fi

  ours_entry=$(sed -n "${ours_top_line},$((ours_next_line-1))p" "$tmpd/ours.md")

  # Find OURS link line.
  ours_version=$(echo "$ours_entry" | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')
  ours_link=$(grep -E "^\[${ours_version}\]:" "$tmpd/ours.md" || echo "")

  # Insert OURS entry into THEIRS above the first "## [" header.
  theirs_header_line=$(grep -nE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$tmpd/theirs.md" | head -1 | cut -d: -f1)
  if [[ ! "$theirs_header_line" =~ ^[0-9]+$ ]]; then
    echo "  ERROR: cannot parse THEIRS CHANGELOG structure" >&2
    git merge --abort
    exit 3
  fi
  {
    sed -n "1,$((theirs_header_line-1))p" "$tmpd/theirs.md"
    echo "$ours_entry"
    sed -n "${theirs_header_line},\$p" "$tmpd/theirs.md"
  } > "$tmpd/merged.md"

  # Append OURS link line if not already in THEIRS.
  if [[ -n "$ours_link" ]] && ! grep -qF "$ours_link" "$tmpd/merged.md"; then
    # Find the first link line; insert OURS above it (newer on top).
    first_link_line=$(grep -nE '^\[[0-9]+\.[0-9]+\.[0-9]+\]:' "$tmpd/merged.md" | head -1 | cut -d: -f1)
    if [[ -n "$first_link_line" ]]; then
      sed -i "${first_link_line}i\\
$ours_link" "$tmpd/merged.md"
    else
      echo "$ours_link" >> "$tmpd/merged.md"
    fi
  fi

  cp "$tmpd/merged.md" CHANGELOG.md
  git add CHANGELOG.md
  echo "  CHANGELOG.md resolved (kept OURS v$ours_version entry + link)"
fi

# ── Derivados (SE-501) ─────────────────────────────────────────────────────
# D no se versiona en main: un conflicto en D (rama anterior al corte) se resuelve sacándolo del
# índice, como scripts/derived.sh drop. Sin regeneración ni re-firma.

d_conflicts=""
while IFS= read -r f; do [[ -n "$f" ]] && is_d "$f" && d_conflicts+="$f"$'\n'; done <<< "$conflicted"
if [[ -n "$d_conflicts" ]]; then
  echo "  resolving derived paths (SE-501: removed from the index)..."
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    git rm -q --cached -- "$f" >/dev/null
  done <<< "$d_conflicts"
fi

# ── Commit merge (only if we resolved conflicts — a clean merge already committed) ──

if [[ "$CLEAN_MERGE" -eq 0 ]]; then
  git commit --no-edit -m "Merge origin/main — auto-resolved CHANGELOG + derived paths

Conflicts resolved by scripts/resolve-pr-conflicts.sh:
- CHANGELOG.md: kept our new version entry + link, rebased on main
- derived paths (SE-501): removed from the index, generated locally"
fi

# ── Push ──────────────────────────────────────────────────────────────────

if [[ "$NO_PUSH" -eq 1 ]]; then
  echo ""
  echo "resolve-pr-conflicts: done (--no-push, skipping git push)"
  exit 0
fi

echo ""
echo "resolve-pr-conflicts: pushing $BRANCH..."
git push origin "$BRANCH" 2>&1 | tail -3

echo ""
echo "resolve-pr-conflicts: ✅ $BRANCH synced with main, PR should now be MERGEABLE"
exit 0
