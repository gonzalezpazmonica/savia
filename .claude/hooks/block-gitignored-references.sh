#!/usr/bin/env bash
set -uo pipefail
# Binarios solo de directorios del sistema no escribibles (barrido-rutas 3): un jq o un python3
# plantado delante en PATH salía 0 sin escribir nada y el guard leía «nada que evaluar». Sin la
# librería no se puede garantizar: fallo cerrado.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/safe-env.sh" 2>/dev/null || { echo "BLOQUEADO [block-gitignored-references]: falta lib/safe-env.sh; no se puede evaluar." >&2; exit 2; }
savia_safe_path
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"
# block-gitignored-references.sh — Bloquea publicación de rutas/contenido gitignored en ficheros N1
# Profile tier: security
# Hook: PreToolUse (Edit|Write)
# Detecta cuando se escribe contenido que referencia rutas gitignored
# (output/*, private-agent-memory/*, config.local/*, scores internos, etc.)
# en ficheros trackeados por git (N1 público).

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "security"
fi

# Read hook input from stdin
INPUT=""
if [[ ! -t 0 ]]; then
  if command -v timeout >/dev/null 2>&1; then
    INPUT=$(timeout 3 cat 2>/dev/null) || true
  else
    INPUT=$(cat 2>/dev/null) || true
  fi
fi
[[ -z "$INPUT" ]] && exit 0

# Sin un jq de confianza que responda no hay extracción fiable: fallo cerrado (antes salía 0 «sin medir»).
if ! savia_jq_ok; then
  echo "BLOQUEADO [block-gitignored-references]: jq no disponible en un directorio de confianza ($PATH); no se puede evaluar." >&2
  exit 2
fi

# Extract file path. Si parece JSON y no se puede leer, fallo cerrado; texto plano no trae ruta.
if ! FILE_PATH=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // .tool_input.path // empty' 2>/dev/null); then
  _trimmed="${INPUT#"${INPUT%%[![:space:]]*}"}"
  if [[ "$_trimmed" == \{* || "$_trimmed" == \[* ]]; then
    echo "BLOQUEADO [block-gitignored-references]: entrada del hook malformada; no se puede evaluar." >&2
    exit 2
  fi
  exit 0
fi
[[ -z "$FILE_PATH" ]] && exit 0
PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"

# dest_git_state <ruta> → ignored | public | norepo | nogit | error. La ruta relativa se resuelve contra el
# proyecto, como la regla 9; un fichero que aún no existe se mira desde su primer directorio existente.
dest_git_state() {
  local p="$1" abs dir
  case "$p" in /*) abs="$p" ;; *) abs="$PROJECT_DIR/$p" ;; esac
  dir=$(dirname "$abs")
  while [[ ! -d "$dir" && "$dir" != "/" ]]; do dir=$(dirname "$dir"); done
  # Solo lo que ignora el propio repo, sin configuración global ni GIT_* heredadas (revisión #1698 r1, P2-3).
  savia_git_repo_state "$dir" "$abs"
}
DEST_STATE=$(dest_git_state "$FILE_PATH")

# Destino privado (escribir EN lo ignorado está bien). El nombre de ruta solo propone; decide git
# (barrido-rutas 1): projects/ tiene más de 1600 ficheros públicos versionados y docs/projects/ casaba
# igual. Dentro de un repo, privado = ignorado; fuera de todo repo se conserva la exención por patrón.
case "$FILE_PATH" in
  */projects/*|projects/*|*.local.*|*/output/*|*private-agent-memory*|*/config.local/*|*/.savia/*|*/.claude/sessions/*|*settings.local.json*)
    [[ "$DEST_STATE" == "ignored" || "$DEST_STATE" == "norepo" ]] && exit 0 ;;
esac

# Skip test files and hook source (they legitimately reference gitignored patterns)
# Match both forward-slash (Unix) and backslash (Windows) path separators.
case "$FILE_PATH" in
  *tests/test-*|*tests/*.bats|*scripts/test-*) exit 0 ;;
  */.opencode/hooks/*|.opencode/hooks/*) exit 0 ;;
  *\\.claude\\hooks\\*) exit 0 ;;
esac

# Skip if file is gitignored (not N1), en el repo del propio fichero y no en el del cwd.
[[ "$DEST_STATE" == "ignored" ]] && exit 0

# Extract content being written
# Un content que no es texto hacía fallar el recorte y `|| exit 0` dejaba pasar sin medir (revisión r1 #1698, P2-3).
if ! CONTENT=$(printf '%s' "$INPUT" | jq -r '(.tool_input.content // .tool_input.new_string // "")[:30000]' 2>/dev/null); then
  echo "BLOQUEADO [block-gitignored-references]: contenido del hook ilegible; no se puede evaluar." >&2
  exit 2
fi
[[ -z "$CONTENT" ]] && exit 0

# === PATTERNS: gitignored paths that should never appear in N1 files ===

VIOLATIONS=""

# 1. Explicit output/ paths with dates (internal reports)
if grep -qE 'output/[0-9]{8}' < <(echo "$CONTENT"); then
  VIOLATIONS="${VIOLATIONS}\n  - Ruta output/ con fecha (informe interno)"
fi

# 2. Private agent memory paths
if grep -qE 'private-agent-memory/[a-z]' < <(echo "$CONTENT"); then
  VIOLATIONS="${VIOLATIONS}\n  - Referencia a private-agent-memory/ (N2 gitignored)"
fi

# 3. config.local/ paths
if grep -qE 'config\.local/' < <(echo "$CONTENT"); then
  VIOLATIONS="${VIOLATIONS}\n  - Referencia a config.local/ (secrets, N2)"
fi

# 4. User profile paths with real slugs (not template)
#    Se compara la ruta, no la línea: nombrar la plantilla al lado no exime a un perfil real.
#    Los marcadores {slug} y {usuario} no casan con el patrón.
if grep -qvxF '.claude/profiles/users/template/' \
   < <(echo "$CONTENT" | grep -oE '\.claude/profiles/users/[a-z][a-z0-9-]+/'); then
  VIOLATIONS="${VIOLATIONS}\n  - Ruta de perfil de usuario real (N3)"
fi

# 5. Audit scores (internal metrics: X.Y/10, XX/100)
if grep -qE '[0-9]+\.[0-9]/10 score|score [0-9]+/100|([0-9]+/100)' < <(echo "$CONTENT"); then
  VIOLATIONS="${VIOLATIONS}\n  - Score de auditoría interna (métrica derivada)"
fi

# 6. Debt-score with concrete values per project
if grep -qE 'debt-score: [0-9]+/10' < <(echo "$CONTENT"); then
  VIOLATIONS="${VIOLATIONS}\n  - Debt-score concreto por proyecto (métrica interna)"
fi

# 7. Vulnerability counts (security audit results)
if grep -qiE '[0-9]+ vulnerabilit(ies|y) found|[0-9]+ resolved.*score' < <(echo "$CONTENT"); then
  VIOLATIONS="${VIOLATIONS}\n  - Conteo de vulnerabilidades (resultado de auditoría interna)"
fi

# 8. .human-maps with project-specific content
if grep -qE 'projects/[a-z][a-z0-9-]+/\.human-maps/' < <(echo "$CONTENT"); then
  VIOLATIONS="${VIOLATIONS}\n  - Ruta .human-maps/ de proyecto (contenido interno)"
fi

# 9. Referencias projects/<nombre>/: se permiten si <nombre> está en la whitelist de .gitignore o
# autorizado por la operadora (scripts/protect-project-privacy.sh --authorize), como línea exacta de
# .claude/.project-authorizations. Ambos se leen del repo del FICHERO EDITADO (no del cwd).
# Fail-closed: sin repo, sin fichero de autorizaciones, ilegible o sin casar exacto → se bloquea.
case "$FILE_PATH" in
  /*) TARGET_DIR="$(dirname "$FILE_PATH")" ;;
  *)  TARGET_DIR="$(dirname "$PROJECT_DIR/$FILE_PATH")" ;;
esac
# El fichero (o su carpeta) puede no existir aún: subir hasta el primer directorio existente.
while [[ ! -d "$TARGET_DIR" && "$TARGET_DIR" != "/" && "$TARGET_DIR" != "." ]]; do
  TARGET_DIR="$(dirname "$TARGET_DIR")"
done
REPO_ROOT="$(git -C "$TARGET_DIR" rev-parse --show-toplevel 2>/dev/null)" || REPO_ROOT=""
GITIGNORE_ROOT="${REPO_ROOT:-$PROJECT_DIR}"
AUTH_FILE=""
[[ -n "$REPO_ROOT" ]] && AUTH_FILE="$REPO_ROOT/.claude/.project-authorizations"

project_allowed() {
  grep -qxF -- "$1" <<<"$WHITELISTED" && return 0
  [[ -n "$AUTH_FILE" && -f "$AUTH_FILE" && -r "$AUTH_FILE" ]] && grep -qxF -- "$1" "$AUTH_FILE" 2>/dev/null
}

if [[ -f "$GITIGNORE_ROOT/.gitignore" ]]; then
  WHITELISTED=$(grep '^!projects/' "$GITIGNORE_ROOT/.gitignore" 2>/dev/null | sed 's|^!projects/||;s|/$||')
  if [[ -n "$WHITELISTED" ]]; then
    for proj in $(echo "$CONTENT" | grep -oE 'projects/[a-z][a-z0-9_-]+/' | sed 's|projects/||;s|/||' | sort -u); do
      project_allowed "$proj" \
        || VIOLATIONS="${VIOLATIONS}\n  - Referencia a projects/$proj/ (proyecto no whitelisteado ni autorizado)"
    done
  fi
fi

# === VERDICT ===

if [[ -n "$VIOLATIONS" ]]; then
  echo "BLOQUEADO: Contenido gitignored detectado en fichero público ($FILE_PATH):" >&2
  printf "$VIOLATIONS\n" >&2
  echo "" >&2
  echo "Usa términos genéricos en lugar de rutas/métricas internas." >&2
  echo "Ver: docs/rules/domain/zero-project-leakage.md" >&2
  exit 2
fi

exit 0
