#!/bin/bash
set -uo pipefail
# block-sensitive-tracking.sh — SE-258 Slice 1
# Bloquea Write / Edit de rutas declaradas N3+ (el índice de git lo cubre scripts/check-staged-sensitive-paths.sh)
# Perfil: security
# aud3: la ruta se resuelve (enlaces, ../, absoluta) a ruta relativa al proyecto antes de comparar con el
# registro, y la entrada ilegible o la ausencia de jq bloquean (exit 2) en lugar de permitir.

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  source "$LIB_DIR/profile-gate.sh" && profile_gate "security"
fi

# Master switch
if [[ "${SAVIA_SENSITIVE_TRACKING:-on}" == "off" ]]; then
  exit 0
fi

# Sin registro no hay nada que aplicar (decisión de diseño vigente; ver nota de la auditoría).
CONFIG="${CLAUDE_PROJECT_DIR:-.}/config/sensitive-paths.yaml"
if [[ ! -f "$CONFIG" ]]; then
  exit 0
fi

INPUT=""
if ! INPUT=$(timeout 3 cat 2>/dev/null); then
  echo "BLOQUEADO [sensitive-tracking]: no se pudo leer la entrada del hook; no se puede evaluar." >&2
  exit 2
fi

# Entrada vacía: nada que evaluar.
[[ -z "$INPUT" ]] && exit 0

if ! command -v jq &>/dev/null; then
  echo "BLOQUEADO [sensitive-tracking]: jq no está disponible; no se puede evaluar la entrada (instala jq)." >&2
  exit 2
fi

if ! PARSED=$(printf '%s' "$INPUT" | jq -er '[(.tool_name // ""), (.tool_input.file_path // "")] | map(if type == "string" then . else error("no textual") end) | join("\u0001")' 2>/dev/null); then
  echo "BLOQUEADO [sensitive-tracking]: entrada del hook malformada; no se puede evaluar." >&2
  exit 2
fi
TOOL="${PARSED%%$'\x01'*}"
FILE_PATH="${PARSED#*$'\x01'}"

if [ "$TOOL" != "Edit" ] && [ "$TOOL" != "Write" ]; then
  exit 0
fi

[ -z "$FILE_PATH" ] && exit 0

# Ruta física relativa a la raíz del proyecto. Fuera del proyecto no hay seguimiento que proteger.
PROJ=$(realpath -m -- "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null) || PROJ=""
if [[ -z "$PROJ" ]]; then
  echo "BLOQUEADO [sensitive-tracking]: no se pudo resolver la raíz del proyecto." >&2
  exit 2
fi
if [[ "$FILE_PATH" == /* ]]; then
  ABS="$FILE_PATH"
else
  ABS="$PROJ/$FILE_PATH"
fi
if ! RESOLVED=$(realpath -m -- "$ABS" 2>/dev/null) || [[ -z "$RESOLVED" ]]; then
  echo "BLOQUEADO [sensitive-tracking]: no se pudo resolver la ruta '$FILE_PATH'." >&2
  exit 2
fi
if [[ "$RESOLVED" == "$PROJ"/* ]]; then
  REL="${RESOLVED#"$PROJ"/}"
else
  exit 0
fi

ALLOWLIST_MATCH=0
while IFS= read -r line; do
  pattern=$(echo "$line" | sed 's/^[[:space:]]*-[[:space:]]*//' | sed 's/[[:space:]]*$//')
  [[ -z "$pattern" ]] && continue
  case "$REL" in
    $pattern) ALLOWLIST_MATCH=1; break ;;
  esac
done < <(sed -n '/^allowlist:/,/^$/p' "$CONFIG" | grep '^[[:space:]]*-[[:space:]]' | sed 's/^[[:space:]]*-[[:space:]]*//' | sed 's/[[:space:]]*$//' | sed 's/^"//; s/"$//' || true)

if [ "$ALLOWLIST_MATCH" -eq 1 ]; then
  exit 0
fi

# Extract patterns from all N-level sections individually to avoid false matches
# when new keys are added between levels and allowlist sections
BLOCKED=0
collect_level_paths() {
  local level="$1"
  sed -n "/^  ${level}:/,/^  [A-Za-z]/p" "$CONFIG" | grep '^[[:space:]]*-[[:space:]]' | sed 's/^[[:space:]]*-[[:space:]]*//' | sed 's/[[:space:]]*$//' | sed 's/^"//; s/"$//'
}

for level in N4 N3 N2; do
  while IFS= read -r pattern; do
    [[ -z "$pattern" ]] && continue
    case "$REL" in
      $pattern)
        BLOCKED=1
        break 2
        ;;
    esac
  done < <(collect_level_paths "$level")
done

if [ "$BLOCKED" -eq 1 ]; then
  echo "BLOCKED [sensitive-tracking]: '$FILE_PATH' matches a protected path. This file must NOT be tracked in the public repo. If this is a test fixture, add the path to the allowlist in config/sensitive-paths.yaml." >&2
  exit 2
fi

exit 0
