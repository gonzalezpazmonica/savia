#!/bin/bash
# pre-commit-review.sh - Code review automatizado pre-commit (Guardian Angel)
# Profile tier: standard
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "standard"
fi

RULES_FILE="${CLAUDE_PROJECT_DIR:-.}/docs/rules/domain/code-review-rules.md"
CACHE_DIR="${CLAUDE_PROJECT_DIR:-.}/output/.review-cache"
mkdir -p "$CACHE_DIR"

# Skip if no rules file
[[ ! -f "$RULES_FILE" ]] && exit 0

# Hash de reglas para invalidación
RULES_HASH=$(sha256sum "$RULES_FILE" | cut -d' ' -f1)
RULES_HASH_FILE="$CACHE_DIR/.rules-hash"

# Si las reglas cambiaron, invalidar toda la caché
if [[ -f "$RULES_HASH_FILE" ]]; then
    OLD_HASH=$(cat "$RULES_HASH_FILE")
    if [[ "$OLD_HASH" != "$RULES_HASH" ]]; then
        # FIX: Check directory exists before trying to delete files in it
        if [[ -d "$CACHE_DIR" ]]; then
            find "$CACHE_DIR" -name "*.passed" -type f -delete 2>/dev/null || true
        fi
        echo "⚠️ Reglas de review cambiadas — caché invalidada"
    fi
fi
echo "$RULES_HASH" > "$RULES_HASH_FILE"

# Anti-bucle: como hook Stop, Claude Code reentra con stop_hook_active=true tras un bloqueo;
# en esa segunda pasada solo se avisa (nunca bloquea dos veces seguidas). El hook de git
# (pre-commit) entra con stdin vacío, así que ahí siempre bloquea.
STOP_ACTIVE=0
if [[ ! -t 0 ]]; then
    HOOK_STDIN=$(timeout 2 cat 2>/dev/null || true)
    grep -qE '"stop_hook_active"[[:space:]]*:[[:space:]]*true' <<<"$HOOK_STDIN" && STOP_ACTIVE=1
fi

# Obtener ficheros staged. Un error de git NO es «nada staged»: se señala y se bloquea
# (fallo cerrado), salvo que no haya repositorio, donde no hay nada que revisar.
GIT_ERR_FILE="$CACHE_DIR/.git-err.$$"
# Fuera de un repositorio `git diff --cached` se comporta como --no-index y falla con el uso:
# se detecta antes con rev-parse (mensaje en C para no depender del idioma).
if ! LC_ALL=C git rev-parse --git-dir >/dev/null 2>"$GIT_ERR_FILE"; then
    grep -qi 'not a git repository' "$GIT_ERR_FILE" && { rm -f "$GIT_ERR_FILE"; exit 0; }
fi
if ! STAGED=$(LC_ALL=C git diff --cached --name-only --diff-filter=ACM 2>"$GIT_ERR_FILE"); then
    GIT_ERR=$(cat "$GIT_ERR_FILE" 2>/dev/null); rm -f "$GIT_ERR_FILE"
    if grep -qi 'not a git repository' <<<"$GIT_ERR"; then
        exit 0
    fi
    echo "ERROR: no se pudo listar los ficheros staged (git falló): ${GIT_ERR:-sin detalle}" >&2
    echo "STATUS: UNKNOWN — la revisión no se ha podido hacer; no se da por buena" >&2
    [[ $STOP_ACTIVE -eq 1 ]] && exit 0
    exit 2
fi
rm -f "$GIT_ERR_FILE"
[[ -z "$STAGED" ]] && exit 0

FAILED=0
SEVERE=0
PASSED=0
CACHED=0
ISSUES=""

for FILE in $STAGED; do
    # Solo revisar código fuente
    case "$FILE" in
        *.cs|*.ts|*.tsx|*.js|*.jsx|*.py|*.go|*.rs|*.php|*.rb|*.java|*.kt|*.swift|*.dart|*.vb|*.cbl) ;;
        *) continue ;;
    esac

    # Hash combinado: contenido staged + reglas
    CONTENT_HASH=$(git show ":$FILE" 2>/dev/null | sha256sum | cut -d' ' -f1)
    COMBINED_HASH=$(echo -n "${CONTENT_HASH}${RULES_HASH}" | sha256sum | cut -d' ' -f1)
    CACHE_FILE="$CACHE_DIR/${COMBINED_HASH}.passed"

    # Cache hit → skip
    if [[ -f "$CACHE_FILE" ]]; then
        CACHED=$((CACHED + 1))
        PASSED=$((PASSED + 1))
        continue
    fi

    # Review básico basado en reglas
    CONTENT=$(git show ":$FILE" 2>/dev/null || true)
    FILE_ISSUES=""

    # Detectar console.log/print en producción (no en tests)
    if [[ "$FILE" != *test* && "$FILE" != *spec* ]]; then
        if echo "$CONTENT" | grep -nE '^\s*(console\.(log|debug)|print\(|System\.out\.print|fmt\.Print)' > /dev/null 2>&1; then
            FILE_ISSUES+="  ⚠️ Debug statements detectados en $FILE\n"
        fi
    fi

    # Detectar hardcoded secrets
    if echo "$CONTENT" | grep -nEi '(password|secret|api[_-]?key|token)\s*=\s*["\x27][^"\x27]{8,}' > /dev/null 2>&1; then
        FILE_ISSUES+="  🔴 Posible secret hardcodeado en $FILE\n"
        SEVERE=$((SEVERE + 1))
    fi

    # Detectar TODO sin ticket
    if echo "$CONTENT" | grep -nE 'TODO[^(]|TODO$|FIXME[^(]|FIXME$|HACK[^(]|HACK$' > /dev/null 2>&1; then
        FILE_ISSUES+="  ⚠️ TODO/FIXME sin ticket en $FILE\n"
    fi

    # Detectar any en TypeScript
    if [[ "$FILE" == *.ts || "$FILE" == *.tsx ]]; then
        if echo "$CONTENT" | grep -nE ':\s*any\b|as\s+any\b|<any>' > /dev/null 2>&1; then
            FILE_ISSUES+="  ⚠️ Uso de 'any' en TypeScript: $FILE\n"
        fi
    fi

    if [[ -n "$FILE_ISSUES" ]]; then
        ISSUES+="$FILE_ISSUES"
        FAILED=$((FAILED + 1))
    else
        # Solo cachear PASSED
        echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $FILE" > "$CACHE_FILE"
        PASSED=$((PASSED + 1))
    fi
done

# Resultado
TOTAL=$((PASSED + FAILED))
if [[ $TOTAL -eq 0 ]]; then
    exit 0
fi

echo "📋 Code Review: $PASSED passed, $FAILED failed ($CACHED cached)" >&2

if [[ $FAILED -gt 0 ]]; then
    echo "" >&2
    echo -e "$ISSUES" >&2
    echo "STATUS: FAILED — Revisar issues antes de finalizar" >&2
else
    echo "STATUS: PASSED" >&2
fi

# Una credencial staged bloquea (exit 2); el resto de avisos de calidad sigue siendo solo
# aviso: el PM decide. Con stop_hook_active no se bloquea otra vez.
if [[ $SEVERE -gt 0 && $STOP_ACTIVE -eq 0 ]]; then
    echo "BLOQUEADO: $SEVERE fichero(s) staged con posible credencial — quítala del commit." >&2
    exit 2
fi
exit 0
