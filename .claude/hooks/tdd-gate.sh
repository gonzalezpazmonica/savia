#!/bin/bash
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"
# tdd-gate.sh — Verifica que existen tests antes de permitir edición de código de producción
# Usado por: developer agents (PreToolUse hook)
# Lógica: Si el agente intenta editar un fichero de producción (.cs, .py, .ts, .go, .rs, .rb, .php, .java)
#         y NO existe un fichero de test correspondiente, BLOQUEA con exit 2.
# Excepción: ficheros de config, migrations, DTOs, y el propio test se permiten siempre.
# Profile tier: standard

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "standard"
fi

# Read stdin with timeout to avoid hanging if no input arrives
# Uses timeout+cat to handle input that may lack trailing newline
INPUT=""
if INPUT=$(timeout 3 cat 2>/dev/null); then
  :
fi

# Parse tool name and file path from JSON
TOOL=""
FILE_PATH=""
if [[ -n "$INPUT" ]]; then
  if command -v jq &>/dev/null; then
    # Fail-closed: entrada no vacía que no es JSON válido se bloquea (no se puede
    # saber qué fichero toca la herramienta).
    if ! printf '%s' "$INPUT" | jq -e . >/dev/null 2>&1; then
      echo "TDD GATE: entrada JSON inválida; bloqueado por seguridad (fail-closed)." >&2
      exit 2
    fi
    TOOL=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null) || TOOL=""
    FILE_PATH=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null) || FILE_PATH=""
  else
    TOOL=$(printf '%s' "$INPUT" | grep -oE '"tool_name"\s*:\s*"[^"]*' | head -1 | sed 's/.*"//' || true)
    FILE_PATH=$(printf '%s' "$INPUT" | grep -oE '"file_path"\s*:\s*"[^"]*' | head -1 | sed 's/.*"//' || true)
  fi
fi

# Solo aplica a Edit y Write
if [ "$TOOL" != "Edit" ] && [ "$TOOL" != "Write" ]; then
  exit 0
fi

[ -z "$FILE_PATH" ] && exit 0

# Normaliza léxicamente la ruta (colapsa //, ./ y ..) ANTES de filtrar:
# «tests/../src/x.py» es src/x.py, no un fichero de tests.
normalize_path() {
  local p="$1" abs="" part
  local -a out=()
  [[ "$p" == /* ]] && abs="/"
  local IFS='/'
  # shellcheck disable=SC2206
  local parts=($p)
  for part in "${parts[@]}"; do
    case "$part" in
      ""|.) ;;
      ..)
        if [ "${#out[@]}" -gt 0 ] && [ "${out[${#out[@]}-1]}" != ".." ]; then
          unset 'out[${#out[@]}-1]'
        elif [ -z "$abs" ]; then
          out+=("..")
        fi
        ;;
      *) out+=("$part") ;;
    esac
  done
  printf '%s%s' "$abs" "${out[*]:-}"
}
FILE_PATH=$(normalize_path "$FILE_PATH")
[ -z "$FILE_PATH" ] && exit 0

# Obtener extensión (insensible a mayúsculas: unsafe.PY es Python)
BASENAME=$(basename "$FILE_PATH")
EXT="${BASENAME##*.}"
EXT="${EXT,,}"

# Solo verificar extensiones de código de producción
case "$EXT" in
  cs|py|ts|tsx|js|jsx|mjs|cjs|go|rs|rb|php|java|kt|kts|swift|dart) ;;
  c|h|cc|cpp|cxx|hpp|hh|m|mm|scala|lua|pl|pm|ex|exs|clj|hs|vue|svelte|zig|vb|fs) ;;
  *) exit 0 ;;
esac

# Excluir ficheros que no necesitan TDD gate
case "$BASENAME" in
  *Test*|*test*|*Spec*|*spec*|*_test.*|*.test.*|*.spec.*) exit 0 ;;
  *Migration*|*migration*|*.dto.*|*DTO*|*.config.*|*Config.*) exit 0 ;;
  *Program.cs|*Startup.cs|*appsettings*|*.csproj|*.sln) exit 0 ;;
  *.d.ts|*.config.ts|*.config.js|tsconfig*|package.json) exit 0 ;;
  Dockerfile|docker-compose*|*.tf|*.tfvars|*.yml|*.yaml) exit 0 ;;
  *.md|*.txt|*.json|*.xml|*.html|*.css|*.scss) exit 0 ;;
esac

# Excluir paths que no son código de producción
case "$FILE_PATH" in
  */test/*|*/tests/*|*/Test/*|*/Tests/*|*/__tests__/*) exit 0 ;;
  */spec/*|*/specs/*|*/Spec/*|*/Specs/*) exit 0 ;;
  */fixtures/*|*/mocks/*|*/stubs/*|*/fakes/*) exit 0 ;;
  */migrations/*|*/Migrations/*|*/seeds/*) exit 0 ;;
  */config/*|*/Config/*|*/scripts/*) exit 0 ;;
esac

# Buscar test correspondiente
DIR=$(dirname "$FILE_PATH")
NAME_NO_EXT="${BASENAME%.*}"
# Try git first (from the edited file's dir, so files outside the workspace
# resolve to THEIR repo), but fall back to current dir or CLAUDE_PROJECT_DIR
# In tests, this will be the TEST_TMPDIR which has .git initialized
# The target directory may not exist yet (first file of a new folder): probe the
# nearest existing ancestor, otherwise `git -C` fails and the lookup silently
# falls back to the session repo and misses the tests that DO exist.
PROBE="$DIR"
while [ -n "$PROBE" ] && [ "$PROBE" != "/" ] && [ ! -d "$PROBE" ]; do
  PROBE=$(dirname "$PROBE")
done
if PROJECT_ROOT=$(git -C "$PROBE" rev-parse --show-toplevel 2>/dev/null); then
  :
elif PROJECT_ROOT=$(git rev-parse --show-toplevel 2>/dev/null); then
  :
elif [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -d "$CLAUDE_PROJECT_DIR" ]; then
  PROJECT_ROOT="$CLAUDE_PROJECT_DIR"
else
  PROJECT_ROOT="."
fi

# Clave de paquete: directorio relativo a la raíz sin componentes neutros
# (src, tests, unit...). Un test solo cuenta si su clave es la del módulo o un
# sufijo de ella (tests/test_x.py plano cubre cualquier módulo; pkgB/tests/ no
# cubre pkgA/).
pkg_key() {
  local d="$1" c
  local -a keep=()
  local IFS='/'
  # shellcheck disable=SC2206
  local comps=($d)
  for c in "${comps[@]}"; do
    # Proyecto de test de .NET (Proj.Tests, Proj.Api.UnitTests) -> su proyecto base.
    if [[ "${c,,}" =~ ^(.+)\.((unit|integration|e2e)?tests?|specs?)$ ]]; then
      c="${c:0:${#BASH_REMATCH[1]}}"
    fi
    case "${c,,}" in
      ""|.|src|source|lib|app|main|test|tests|__tests__|spec|specs|unit|integration|e2e) ;;
      *) keep+=("$c") ;;
    esac
  done
  printf '%s' "${keep[*]:-}"
}
rel_dir() {
  local d="$1" root="$2"
  if [[ "$d" == /* ]]; then
    if [[ "$d" == "$root" ]]; then d=""
    elif [[ "$d" == "$root"/* ]]; then d="${d#"$root"/}"
    else
      local rp rr
      rp=$(realpath -m -- "$d" 2>/dev/null) || rp="$d"
      rr=$(realpath -m -- "$root" 2>/dev/null) || rr="$root"
      if [[ "$rp" == "$rr" ]]; then d=""
      elif [[ "$rp" == "$rr"/* ]]; then d="${rp#"$rr"/}"
      else d="${d#/}"; fi
    fi
  fi
  printf '%s' "$d"
}
SRC_KEY=$(pkg_key "$(rel_dir "$DIR" "$PROJECT_ROOT")")

# Buscar test files que coincidan por nombre Y por paquete
TESTS_FOUND=""
while IFS= read -r CAND; do
  [ -z "$CAND" ] && continue
  T_KEY=$(pkg_key "$(rel_dir "$(dirname "$CAND")" "$PROJECT_ROOT")")
  if [ -z "$T_KEY" ] || [ "$T_KEY" = "$SRC_KEY" ] || [[ "$SRC_KEY" == */"$T_KEY" ]]; then
    TESTS_FOUND="$CAND"
    break
  fi
done < <(find "$PROJECT_ROOT" -type f \( \
  -iname "${NAME_NO_EXT}Test.*" -o \
  -iname "${NAME_NO_EXT}Tests.*" -o \
  -iname "${NAME_NO_EXT}.test.*" -o \
  -iname "${NAME_NO_EXT}.spec.*" -o \
  -iname "${NAME_NO_EXT}_test.*" -o \
  -iname "test_${NAME_NO_EXT}.*" \
  \) -not -path '*/node_modules/*' -not -path '*/.git/*' 2>/dev/null)

if [ -z "$TESTS_FOUND" ]; then
  echo "TDD GATE: No se encontraron tests para '$BASENAME' en su paquete. Escribe los tests ANTES de implementar el código de producción. Busca o crea: ${NAME_NO_EXT}Test.${EXT} o ${NAME_NO_EXT}.test.${EXT}" >&2
  exit 2
fi

exit 0
