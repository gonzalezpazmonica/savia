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
# Override: export SAVIA_ALLOW_CROSS_PROJECT=1 before running the tool call.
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

# AUD3: el destino real se resuelve (cwd, componentes .., enlaces simbólicos) antes de compararlo con
# cada proyecto. Un JSON no analizable, o una herramienta de fichero sin ruta, se deniega (fail-closed).
_block() {
  echo "BLOCKED [Project Isolation Gate]: $1" >&2
  exit 2
}

TOOL_NAME=""; CWD_IN=""; TARGETS=""
_trim="${HOOK_INPUT#"${HOOK_INPUT%%[![:space:]]*}"}"
if [[ -n "$_trim" ]]; then
  command -v jq >/dev/null 2>&1 || _block "jq no disponible: no se puede evaluar la entrada."
  PARSED=$(printf '%s' "$HOOK_INPUT" | jq -r '
    [(.tool_name // ""), (.cwd // ""),
     ((.tool_input // {}) | [.file_path, .filePath, .path, .notebook_path] | map(select(type=="string")) | .[])
    ] | .[]' 2>/dev/null) || _block "entrada del hook no analizable (JSON inválido)."
  { IFS= read -r TOOL_NAME; IFS= read -r CWD_IN; TARGETS=$(cat); } <<<"$PARSED"
  case "$TOOL_NAME" in
    Read|Edit|MultiEdit|Write|NotebookEdit)
      [[ -n "$TARGETS" ]] || _block "$TOOL_NAME sin ruta evaluable." ;;
  esac
fi

BASE_DIR="${CWD_IN:-$PWD}"
PROJECTS_REAL=$(realpath -m -- "$PROJECTS_DIR" 2>/dev/null) || _block "no se pudo resolver projects/."
ACTIVE_REAL=$(realpath -m -- "$PROJECTS_DIR/$ACTIVE" 2>/dev/null) || _block "no se pudo resolver el proyecto activo."

_resolve() {
  local t="$1"
  [[ "$t" == "~"* ]] && t="${HOME}${t#\~}"
  [[ "$t" == /* ]] || t="$BASE_DIR/$t"
  realpath -m -- "$t" 2>/dev/null
}

# Proyectos referenciados: por destino real y, como antes, por referencia textual en la entrada.
# Solo cuenta un directorio de proyecto existente (ficheros sueltos como projects/README.md y proyectos
# que aún no existen no son una zona de confianza). Cada proyecto se compara por su ruta REAL, de modo
# que un proyecto cuyo directorio es un enlace hacia fuera de projects/ también queda protegido.
declare -A SEEN=()
RTS=()
while IFS= read -r t; do
  [[ -n "$t" ]] || continue
  rt=$(_resolve "$t") || _block "no se pudo resolver '$t'."
  RTS+=("$rt")
done <<<"$TARGETS"

for proj_dir in "$PROJECTS_DIR"/*/; do
  [[ -d "$proj_dir" ]] || continue
  pname=$(basename "$proj_dir")
  preal=$(realpath -m -- "${proj_dir%/}" 2>/dev/null) || _block "no se pudo resolver el proyecto '$pname'."
  for rt in "${RTS[@]}"; do
    if [[ "$rt" == "$preal" || "$rt" == "$preal"/* ]]; then SEEN["$pname"]=1; fi
  done
  if printf '%s' "$HOOK_INPUT" | grep -q "projects/${pname}/" 2>/dev/null; then SEEN["$pname"]=1; fi
done

for pname in "${!SEEN[@]}"; do
  [[ "$pname" == "$ACTIVE" ]] && continue
  [[ "$pname" == "savia-web" ]] && continue
  [[ "$(realpath -m -- "$PROJECTS_DIR/$pname" 2>/dev/null)" == "$ACTIVE_REAL" ]] && continue
  if [[ "${SAVIA_ALLOW_CROSS_PROJECT:-0}" == "1" ]]; then
    # Override activo: el registro de auditoría es condición del permiso.
    AUDIT_LOG="${WORKSPACE}/output/cross-project-audit.jsonl"
    ts=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")
    { mkdir -p "$(dirname "$AUDIT_LOG")" && \
      printf '{"ts":"%s","active":"%s","cross_ref":"%s","override":true}\n' "$ts" "$ACTIVE" "$pname" >> "$AUDIT_LOG"; } 2>/dev/null \
      || _block "override cross-project sin poder escribir la auditoría ($AUDIT_LOG)."
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"CROSS-PROJECT (override allowed): %s while active is %s"}}\n' "$pname" "$ACTIVE"
    continue
  fi
  echo "BLOCKED [Project Isolation Gate]: cross-project ref to '$pname' while active is '$ACTIVE'." >&2
  echo "  Override (one-shot): SAVIA_ALLOW_CROSS_PROJECT=1 <command>" >&2
  echo "  Or: change active project (.savia/active-project)." >&2
  exit 2
done

exit 0
