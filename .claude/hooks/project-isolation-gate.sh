#!/usr/bin/env bash
set -uo pipefail
# project-isolation-gate.sh — SE-093 Zero Project Leakage: enforce trust zones.
# PreToolUse hook. BLOCKS cross-project references unless SAVIA_ALLOW_CROSS_PROJECT=1.
#
# Trust zones (jailbreak research §3.4): each project is a zone with its own
# trust boundary. Data crossing the boundary requires explicit consent. WARN
# without enforcement (previous behavior) was insufficient — promoted to BLOCK
# with override per SE-073 (defense-in-depth, capability-based isolation).
#
# Auditoría externa 2026-12-11: la comparación ya no es solo textual. Las rutas
# del JSON se resuelven (../, symlinks del prefijo existente) y se comparan con
# projects/<activo>. Entrada no evaluable (JSON roto, sin python3) → fail-closed.
#
# Override: export SAVIA_ALLOW_CROSS_PROJECT=1 before running the tool call.
# GIT_* heredadas mandan sobre el cwd: la raíz del workspace sería la de otro repo.
for _v in $(compgen -e GIT_); do unset "$_v"; done
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

HOOK_INPUT=$(timeout 2 cat /dev/stdin 2>/dev/null) || true
: "${HOOK_INPUT:=}"

WORKSPACE="${SAVIA_WORKSPACE_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
ACTIVE_FILE="${WORKSPACE}/.savia/active-project"
ACTIVE=""
[[ -n "${SAVIA_ACTIVE_PROJECT:-}" ]] && ACTIVE="$SAVIA_ACTIVE_PROJECT"
[[ -z "$ACTIVE" ]] && [[ -f "$ACTIVE_FILE" ]] && ACTIVE=$(head -1 "$ACTIVE_FILE" 2>/dev/null | tr -d '[:space:]')
[[ -z "$ACTIVE" ]] && exit 0  # no active project → nothing to enforce

PROJECTS_DIR="${WORKSPACE}/projects"
[[ ! -d "$PROJECTS_DIR" ]] && exit 0

[[ -z "${HOOK_INPUT//[[:space:]]/}" ]] && exit 0  # nothing to evaluate

fail_closed() {
  echo "BLOCKED [Project Isolation Gate]: $1 (active project: '$ACTIVE'). Fail-closed." >&2
  exit 2
}

# Projects referenced by a RESOLVED path (../ and symlinks followed).
# Output: INVALID when the input is not a JSON object, else one project name per line.
RESOLVED_REFS=$(printf '%s' "$HOOK_INPUT" | python3 -c '
import json, os, sys
ws, active = sys.argv[1], sys.argv[2]
try:
    data = json.loads(sys.stdin.read())
except Exception:
    print("INVALID"); sys.exit(0)
if not isinstance(data, dict):
    print("INVALID"); sys.exit(0)
ti = data.get("tool_input")
if not isinstance(ti, dict):
    sys.exit(0)
root = os.path.realpath(os.path.join(ws, "projects"))
lexroot = os.path.join(ws, "projects")
seen = []
for key in ("file_path", "filePath", "path", "notebook_path"):
    v = ti.get(key)
    if not isinstance(v, str) or not v:
        continue
    v = v.replace("\\", "/")
    joined = v if os.path.isabs(v) else os.path.join(ws, v)
    # Dos vistas: la normalizada lexicamente (../ sin seguir enlaces: atrapa un
    # proyecto ajeno que sea symlink hacia fuera del workspace) y la real.
    for cand, base in ((os.path.normpath(joined), lexroot),
                       (os.path.realpath(joined), root)):
        rel = os.path.relpath(cand, base)
        if rel == "." or rel == ".." or rel.startswith("../"):
            continue
        name = rel.split("/")[0]
        if name not in (active, "savia-web") and name not in seen:
            seen.append(name)
for n in seen:
    print(n)
' "$WORKSPACE" "$ACTIVE" 2>/dev/null) || fail_closed "no se pudo evaluar la entrada (python3 ausente o error)"

[[ "$RESOLVED_REFS" == "INVALID" ]] && fail_closed "entrada JSON no valida: no se puede comprobar la ruta"

# Candidate projects: resolved paths + literal "projects/<name>/" mentions anywhere in the input
declare -A CANDIDATES=()
while IFS= read -r n; do
  [[ -n "$n" ]] && CANDIDATES["$n"]=1
done <<< "$RESOLVED_REFS"
for proj_dir in "$PROJECTS_DIR"/*/; do
  [[ -d "$proj_dir" ]] || continue
  pname=$(basename "$proj_dir")
  [[ "$pname" == "$ACTIVE" || "$pname" == "savia-web" ]] && continue
  # Sin tubería: con pipefail, el SIGPIPE de grep -q escondía el acierto en entradas de más de 64 KB.
  if grep -q "projects/${pname}/" < <(printf '%s' "$HOOK_INPUT") 2>/dev/null; then
    CANDIDATES["$pname"]=1
  fi
done

for pname in "${!CANDIDATES[@]}"; do
  [[ "$pname" == "$ACTIVE" || "$pname" == "savia-web" ]] && continue
  if [[ "${SAVIA_ALLOW_CROSS_PROJECT:-0}" == "1" ]]; then
    # Override active: log to audit but allow
    AUDIT_LOG="${WORKSPACE}/output/cross-project-audit.jsonl"
    mkdir -p "$(dirname "$AUDIT_LOG")" 2>/dev/null || true
    ts=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")
    printf '{"ts":"%s","active":"%s","cross_ref":"%s","override":true}\n' \
      "$ts" "$ACTIVE" "$pname" >> "$AUDIT_LOG" 2>/dev/null || true
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"CROSS-PROJECT (override allowed): %s while active is %s"}}\n' "$pname" "$ACTIVE"
    continue
  fi
  # BLOCK
  echo "BLOCKED [Project Isolation Gate]: cross-project ref to '$pname' while active is '$ACTIVE'." >&2
  echo "  Override (one-shot): SAVIA_ALLOW_CROSS_PROJECT=1 <command>" >&2
  echo "  Or: change active project (.savia/active-project)." >&2
  exit 2
done

exit 0
