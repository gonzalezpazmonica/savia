#!/bin/bash
set -uo pipefail
# tren-final: de main (tren A) los saltos de enlace intermedios; de la PR 1837 (tren B) el evento estricto y el registro con sensitive-registry.py que bloquea si no se interpreta.
# La 1838 (tren C) no añade reglas en este guard: las suyas ya estaban en la versión de la 1837.
# block-sensitive-tracking.sh — SE-258 Slice 1
# Bloquea Write / Edit de rutas declaradas N3+ (el índice de git lo cubre scripts/check-staged-sensitive.sh)
# Perfil: security
# aud3: la ruta se normaliza (../, absoluta) y se compara con el registro tanto en su forma lógica
# (la que escribe el agente, sin seguir enlaces) como en su forma física (enlaces resueltos); basta que
# una de las dos sea una ruta protegida para bloquear. La entrada ilegible o la ausencia de jq bloquean
# (exit 2) en lugar de permitir. Un evento sin los campos esperados también bloquea; el stdin vacío
# (no hay evento) sale 0.

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  source "$LIB_DIR/profile-gate.sh" && profile_gate "security"
fi

# Master switch
if [[ "${SAVIA_SENSITIVE_TRACKING:-on}" == "off" ]]; then
  exit 0
fi

# Sin registro no hay nada que aplicar (decisión de diseño vigente; ver nota de la auditoría). Un
# registro presente que no se pueda leer o interpretar (enlace roto, directorio, YAML inválido,
# esquema incompleto) bloquea.
CONFIG="${CLAUDE_PROJECT_DIR:-.}/config/sensitive-paths.yaml"
CONFIG_DIR="${CONFIG%/*}"
if [[ ! -e "$CONFIG" && ! -L "$CONFIG" ]] && [[ ! -d "$CONFIG_DIR" || -x "$CONFIG_DIR" ]]; then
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

# Un evento incompleto no es un permiso (HOLD PR 1825): se exige un único objeto JSON con tool_name y,
# en Edit/Write, tool_input.file_path, ambos texto no vacío. Los campos ausentes nunca se rellenan.
# shellcheck disable=SC2016
if ! PARSED=$(printf '%s' "$INPUT" | jq -ers '
  def text: if type == "string" and . != "" then . else error("campo ausente o no textual") end;
  if length != 1 or (.[0] | type) != "object" then error("se espera un único objeto") else .[0] end
  | (.tool_name | text) as $tool
  | if $tool == "Edit" or $tool == "Write"
    then [$tool, (.tool_input.file_path | text)]
    else [$tool, ""]
    end
  | join("\u0001")' 2>/dev/null); then
  echo "BLOQUEADO [sensitive-tracking]: entrada del hook malformada; no se puede evaluar." >&2
  exit 2
fi
TOOL="${PARSED%%$'\x01'*}"
FILE_PATH="${PARSED#*$'\x01'}"

if [ "$TOOL" != "Edit" ] && [ "$TOOL" != "Write" ]; then
  exit 0
fi

# Rutas relativas a la raíz del proyecto, en forma lógica (sin seguir enlaces) y física (enlaces
# resueltos). Fuera del proyecto no hay seguimiento que proteger.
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
if ! LOGICAL=$(realpath -m -s -- "$ABS" 2>/dev/null) || [[ -z "$LOGICAL" ]]; then
  echo "BLOQUEADO [sensitive-tracking]: no se pudo normalizar la ruta '$FILE_PATH'." >&2
  exit 2
fi

CANDIDATES=()
if [[ "$RESOLVED" == "$PROJ"/* ]]; then
  CANDIDATES+=("${RESOLVED#"$PROJ"/}")
fi
if [[ "$LOGICAL" == "$PROJ"/* ]]; then
  CANDIDATES+=("${LOGICAL#"$PROJ"/}")
fi
# Formas intermedias: cada enlace simbólico del camino se sustituye por su destino, un salto cada vez,
# y cada paso se normaliza en forma lógica. Un enlace del proyecto que acaba fuera de él pero cruza una
# ruta protegida (alias -> .claude/external-memory/auto -> fuera) queda así visible.
CUR="$LOGICAL"
for _hop in $(seq 1 40); do
  PREFIX="$CUR"
  LINK=""
  while [[ "$PREFIX" != "/" && -n "$PREFIX" ]]; do
    if [[ -L "$PREFIX" ]]; then LINK="$PREFIX"; break; fi
    PREFIX="$(dirname -- "$PREFIX")"
  done
  [[ -z "$LINK" ]] && break
  TARGET=$(readlink -- "$LINK") || break
  [[ "$TARGET" != /* ]] && TARGET="$(dirname -- "$LINK")/$TARGET"
  CUR=$(realpath -m -s -- "$TARGET${CUR#"$LINK"}" 2>/dev/null) || break
  if [[ "$CUR" == "$PROJ"/* ]]; then
    CANDIDATES+=("${CUR#"$PROJ"/}")
  fi
done

# Ninguna forma cae dentro del proyecto: no hay seguimiento que proteger.
[[ ${#CANDIDATES[@]} -eq 0 ]] && exit 0

if [[ ! -f "$CONFIG" || ! -r "$CONFIG" ]] ||
  ! RECORDS=$(timeout 5 python3 "$LIB_DIR/sensitive-registry.py" "$CONFIG"); then
  echo "BLOQUEADO [sensitive-tracking]: registro '$CONFIG' ilegible o no interpretable; no se puede evaluar (requiere python3 y PyYAML)." >&2
  exit 2
fi
ALLOWLIST_PATTERNS=""
PROTECTED_PATTERNS=""
while IFS=$'\t' read -r level pattern; do
  if [[ "$level" == ALLOW ]]; then
    ALLOWLIST_PATTERNS+="$pattern"$'\n'
  else
    PROTECTED_PATTERNS+="$pattern"$'\n'
  fi
done <<< "$RECORDS"

# Una forma de la ruta queda exenta si coincide con la lista de permitidos; bloquea si, sin estar
# exenta, coincide con una ruta protegida.
rel_blocked() {
  local rel="$1" pattern
  while IFS= read -r pattern; do
    [[ -z "$pattern" ]] && continue
    # shellcheck disable=SC2254
    case "$rel" in $pattern) return 1 ;; esac
  done <<< "$ALLOWLIST_PATTERNS"
  while IFS= read -r pattern; do
    [[ -z "$pattern" ]] && continue
    # shellcheck disable=SC2254
    case "$rel" in $pattern) return 0 ;; esac
  done <<< "$PROTECTED_PATTERNS"
  return 1
}

BLOCKED=0
for rel in "${CANDIDATES[@]}"; do
  if rel_blocked "$rel"; then
    BLOCKED=1
    break
  fi
done

if [ "$BLOCKED" -eq 1 ]; then
  echo "BLOCKED [sensitive-tracking]: '$FILE_PATH' matches a protected path. This file must NOT be tracked in the public repo. If this is a test fixture, add the path to the allowlist in config/sensitive-paths.yaml." >&2
  exit 2
fi

exit 0
