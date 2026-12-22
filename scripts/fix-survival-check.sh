#!/usr/bin/env bash
# fix-survival-check.sh — SPEC-188 F4 — Weekly fix survival audit
set -uo pipefail
#
# Scans git log for fix commits over the last N days, verifies each fix
# is still present in main (not reverted), and reports survival metrics.
#
# Usage:
#   bash scripts/fix-survival-check.sh [--days 7] [--json] [--branch main]
#
# Output JSON:
#   {
#     "week": "YYYY-WNN",
#     "checked_at": "ISO-8601",
#     "days_back": 7,
#     "fixes_total": N,
#     "fixes_survived": N,
#     "survival_rate": 0.XX,
#     "reverted": [{"commit": "abc123", "subject": "...", "reason": "revert detected"}]
#   }
#   reason: "revert detected" (git revert en la ventana) o
#           "change no longer present" (eliminado a mano: ninguna línea añadida
#           por el fix sigue en el fichero). Un fallo interno sale con código 2.
#
# Cron example (weekly, Monday 06:00):
#   0 6 * * 1 cd /path/to/savia && bash scripts/fix-survival-check.sh --json
#
# Ref: SPEC-188 P4 — Diagnostic Quality Metrics
set -uo pipefail

REPO_ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
DAYS=7
JSON_MODE=false
BRANCH="main"

# ── Argument parsing ──────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "${1:-}" in
    --days)   DAYS="${2:-7}"; shift 2 ;;
    --json)   JSON_MODE=true; shift ;;
    --branch) BRANCH="${2:-main}"; shift 2 ;;
    *)        shift ;;
  esac
done

# L1/L2: --days llega a `date -d`, al Python de respaldo y al JSON de salida.
# Solo un entero validado sigue adelante; lo demás sale con error (fallo cerrado).
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/uint.sh
source "$SCRIPT_DIR/lib/uint.sh" 2>/dev/null || { echo "ERROR: cannot load $SCRIPT_DIR/lib/uint.sh" >&2; exit 2; }
require_uint "--days" "$DAYS" 36500

# ── Helpers ───────────────────────────────────────────────────────────────
iso_now() { date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || python3 -c "from datetime import datetime, timezone; print(datetime.now(timezone.utc).isoformat())"; }
week_label() { date -u +"%G-W%V" 2>/dev/null || python3 -c "from datetime import date; d=date.today(); print(f'{d.isocalendar()[0]}-W{d.isocalendar()[1]:02d}')"; }
since_date() { date -u -d "$1 days ago" +"%Y-%m-%d" 2>/dev/null || python3 -c 'import sys; from datetime import date, timedelta; print((date.today()-timedelta(days=int(sys.argv[1]))).isoformat())' "$1"; }

require_git() {
  if ! git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    echo '{"error":"not a git repository","fixes_total":0,"fixes_survived":0,"survival_rate":0}' >&2
    exit 1
  fi
}

require_git

SINCE=$(since_date "$DAYS")
CHECKED_AT=$(iso_now)
WEEK=$(week_label)

# ── Find fix commits in the last DAYS days ────────────────────────────────
# Match commits with subject starting with fix(, fix:, hotfix(, hotfix:, revert "fix
# BRANCH va como revisión: `--branches=main` sin comodín significa `refs/heads/main/*`
# y no devuelve nada, así que el recuento salía siempre en cero.
# AUD13 P2: fallo cerrado. Una ref inexistente o un `git log` fallido no son
# «cero fixes» ni tasa perfecta: salen con error (código 2).
fail_closed() {
  # El mensaje va por argv, no dentro de un JSON montado a mano (lint-dato-en-filtro).
  python3 -I -c 'import json,sys
print(json.dumps({"error":sys.argv[1],"fixes_total":0,"fixes_survived":0,"survival_rate":0},separators=(",",":"),ensure_ascii=False))' \
    "$1" >&2 || printf 'ERROR: %s\n' "$1" >&2
  exit 2
}

git -C "$REPO_ROOT" rev-parse --verify --quiet --end-of-options "${BRANCH}^{commit}" >/dev/null \
  || fail_closed "ref not found: ${BRANCH}"

LOG_ERR=$(mktemp) || fail_closed "cannot create temp file"
trap 'rm -f "$LOG_ERR"' EXIT
FIX_LOG=$(git -C "$REPO_ROOT" log --since="$SINCE" --format="%H %s" "$BRANCH" -- 2>"$LOG_ERR") \
  || fail_closed "git log failed: $(tr '\n' ' ' < "$LOG_ERR")"
FIX_COMMITS=$(printf '%s\n' "$FIX_LOG" \
  | grep -E '^[0-9a-f]{40} (fix[:(]|hotfix[:(]|bugfix[:(])' \
  | awk '{print $1}' \
  | head -200 \
  || true)

# AUD13 P1: ¿sigue presente el cambio del fix en BRANCH? Presente si alguna línea
# añadida (no vacía) por el fix sigue en ese fichero. Un fix que solo borra líneas,
# o sin líneas añadidas, se considera presente (no se puede afirmar lo contrario).
#
# Límites conocidos de la heurística (documentados, no resueltos): un fichero
# renombrado después del fix o un reformateo que solo cambia espacios se leen
# como «eliminado». Las líneas triviales (solo puntuación o una palabra clave de
# cierre como fi/done/end) no cuentan como evidencia de presencia.
# Devuelve 0 = presente, 1 = eliminado, 2 = fallo interno (el llamador falla cerrado).
fix_change_present() {
  local diff rc
  diff=$(git -C "$REPO_ROOT" -c core.quotepath=off show --format= --unified=0 --no-color --src-prefix=a/ --dst-prefix=b/ "$1" -- 2>"$LOG_ERR") \
    || return 2
  printf '%s\n' "$diff" | python3 -c '
import re, subprocess, sys
def main():
    repo, ref = sys.argv[1], sys.argv[2]
    TRIVIAL_WORDS = {"fi", "done", "end", "esac", "then", "else", "do", "begin", "endif", "endfor", "endwhile"}
    def meaningful(s):
        return bool(re.search(r"\w", s)) and s not in TRIVIAL_WORDS
    added, cur = {}, None
    for raw in sys.stdin.buffer.read().decode("utf-8", "replace").splitlines():
        if raw.startswith("+++ "):
            p = raw[4:].rstrip("\t")  # git añade un tabulador final si la ruta tiene espacios
            cur = None if p == "/dev/null" else p.removeprefix("b/")
            if cur is not None:
                added.setdefault(cur, [])
        elif cur is not None and raw.startswith("+") and meaningful(raw[1:].strip()):
            added[cur].append(raw[1:].strip())
    for path, lines in added.items():
        if not lines:
            continue
        r = subprocess.run(["git", "-c", "core.quotepath=off", "-C", repo, "show", ref + ":" + path], capture_output=True)
        if r.returncode != 0:
            continue
        have = {l.strip() for l in r.stdout.decode("utf-8", "replace").splitlines()}
        if any(l in have for l in lines):
            sys.exit(0)
    sys.exit(1 if any(added.values()) else 0)
try:
    main()
except Exception:  # una excepcion real sale con 1 = «eliminado»: falla cerrado con 2
    sys.exit(2)
' "$REPO_ROOT" "$BRANCH"
  rc=$?
  [[ $rc -eq 0 || $rc -eq 1 ]] && return $rc
  return 2
}

TOTAL=0
SURVIVED=0
REVERTED_LIST=""
WINDOW_BODIES=""
if [[ -n "$FIX_COMMITS" ]]; then
  WINDOW_BODIES=$(git -C "$REPO_ROOT" log --since="$SINCE" --format="%B" "$BRANCH" -- 2>"$LOG_ERR") \
    || fail_closed "git log failed: $(tr '\n' ' ' < "$LOG_ERR")"
fi

if [[ -n "$FIX_COMMITS" ]]; then
  while IFS= read -r commit; do
    [[ -z "$commit" ]] && continue
    TOTAL=$((TOTAL + 1))

    SUBJECT=$(git -C "$REPO_ROOT" log -1 --format="%s" "$commit" 2>/dev/null || echo "unknown")

    # Check if a revert of this commit exists in the same window
    # A revert commit references the original SHA in its message: "Revert "...", "This reverts commit SHA"
    # `git revert` deja el SHA original en el cuerpo ("This reverts commit <sha>"),
    # no en el asunto: se busca ahí.
    REASON=""
    if printf '%s\n' "$WINDOW_BODIES" | grep -qF "reverts commit ${commit}"; then
      REASON="revert detected"
    else
      fix_change_present "$commit"
      PRESENT_RC=$?
      if [[ $PRESENT_RC -eq 1 ]]; then
        REASON="change no longer present"
      elif [[ $PRESENT_RC -ne 0 ]]; then
        fail_closed "cannot verify fix ${commit:0:7}: $(tr '\n' ' ' < "$LOG_ERR")"
      fi
    fi

    if [[ -n "$REASON" ]]; then
      # Reverted or manually removed — did not survive
      SHORT="${commit:0:7}"
      SUBJECT_ESC=${SUBJECT//\\/\\\\}
      SUBJECT_ESC=${SUBJECT_ESC//\"/\\\"}
      REVERTED_LIST="${REVERTED_LIST}{\"commit\":\"${SHORT}\",\"subject\":\"${SUBJECT_ESC}\",\"reason\":\"${REASON}\"},"
    else
      SURVIVED=$((SURVIVED + 1))
    fi
  done <<< "$FIX_COMMITS"
fi

# ── Compute survival rate ─────────────────────────────────────────────────
if [[ "$TOTAL" -eq 0 ]]; then
  RATE="1.0"
else
  # Contadores validados y por argv: nada se interpola en el programa (L2).
  require_uint "fixes_survived" "$SURVIVED"
  require_uint "fixes_total" "$TOTAL"
  RATE=$(python3 -c 'import sys; print(round(int(sys.argv[1]) / int(sys.argv[2]), 4))' "$SURVIVED" "$TOTAL") \
    || { echo "ERROR: could not compute survival rate" >&2; exit 2; }
fi

# ── Strip trailing comma from reverted list ───────────────────────────────
REVERTED_ARRAY="[${REVERTED_LIST%,}]"

# ── Output ────────────────────────────────────────────────────────────────
OUTPUT="{\"week\":\"${WEEK}\",\"checked_at\":\"${CHECKED_AT}\",\"days_back\":${DAYS},\"fixes_total\":${TOTAL},\"fixes_survived\":${SURVIVED},\"survival_rate\":${RATE},\"reverted\":${REVERTED_ARRAY}}"

if $JSON_MODE; then
  echo "$OUTPUT" | python3 -m json.tool 2>/dev/null || echo "$OUTPUT"
else
  echo "Fix Survival Report — ${WEEK}"
  echo "  Period:   last ${DAYS} days (since ${SINCE})"
  echo "  Fixes:    ${SURVIVED}/${TOTAL} survived"
  echo "  Rate:     ${RATE}"
  if [[ "$REVERTED_LIST" != "" ]]; then
    echo "  Reverted:"
    echo "$REVERTED_ARRAY" | python3 -c "
import sys, json
for r in json.load(sys.stdin):
    print('    -', r['commit'], r['subject'][:60])
" 2>/dev/null || true
  fi
fi
