#!/usr/bin/env bash
set -uo pipefail
# sync-github-metadata.sh — Update GitHub repo metadata
# SPEC: SE-011 (AC11-13)
# Idempotent: safe to run multiple times.
# Escribe en GitHub: exige --confirm explícito (Rule 3). Sin él, solo muestra el plan.
# Sale con código != 0 si falla cualquier actualización.

CONFIRM=0
for arg in "$@"; do
  case "$arg" in
    --confirm) CONFIRM=1 ;;
    *) echo "ERROR: argumento desconocido: $arg (uso: $0 --confirm)" >&2; exit 2 ;;
  esac
done

command -v gh >/dev/null 2>&1 || { echo "ERROR: gh CLI required" >&2; exit 2; }

REPO=$(gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>/dev/null) || { echo "ERROR: not in a GitHub repo" >&2; exit 2; }
echo "Syncing metadata for: $REPO"
FAILS=0

if [ "$CONFIRM" -ne 1 ]; then
  echo "ERROR: este script modifica el repo $REPO en GitHub; confirma con --confirm" >&2
  exit 2
fi

# Description
DESCRIPTION="Sovereign agentic architecture for PMs and dev teams. MIT. Zero vendor lock-in. Core + opt-in Enterprise modules."
echo "  Description: $DESCRIPTION"
gh repo edit "$REPO" --description "$DESCRIPTION" 2>/dev/null || { echo "  ERROR: could not update description" >&2; FAILS=$((FAILS+1)); }

# Topics
TOPICS="agentic,mcp,ai-sovereignty,spec-driven-development,ai-act,enterprise-ai,agent-framework,claude-code,project-management,devops"
echo "  Topics: $TOPICS"
for topic in ${TOPICS//,/ }; do
  gh repo edit "$REPO" --add-topic "$topic" 2>/dev/null || { echo "  ERROR: could not add topic $topic" >&2; FAILS=$((FAILS+1)); }
done

# Homepage (docs/enterprise/overview.md on GitHub)
HOMEPAGE="https://github.com/$REPO/blob/main/docs/enterprise/overview.md"
echo "  Homepage: $HOMEPAGE"
gh repo edit "$REPO" --homepage "$HOMEPAGE" 2>/dev/null || { echo "  ERROR: could not update homepage" >&2; FAILS=$((FAILS+1)); }

if [ "$FAILS" -gt 0 ]; then
  echo "FAILED: $FAILS update(s) failed" >&2
  exit 1
fi
echo "Done."
