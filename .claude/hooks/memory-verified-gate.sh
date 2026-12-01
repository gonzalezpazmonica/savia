#!/usr/bin/env bash
set -uo pipefail
# Binarios solo de directorios del sistema no escribibles (barrido-rutas 3): un jq o un python3
# plantado delante en PATH salía 0 sin escribir nada y el guard leía «nada que evaluar». Sin la
# librería no se puede garantizar: fallo cerrado.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/safe-env.sh" 2>/dev/null || { echo "BLOQUEADO [memory-verified-gate]: falta lib/safe-env.sh; no se puede evaluar." >&2; exit 2; }
savia_safe_path
# memory-verified-gate.sh — SE-072 Verified Memory axiom (No Execution, No Memory)
# Event: PreToolUse | Matcher: Write | Tier: standard
#
# Blocks Write to ~/.claude/projects/<proyecto>/memory/*.md (any project slug) unless
# the content includes a citation pattern proving provenance:
#   - file:path[:line] reference (e.g. scripts/foo.sh:42)
#   - Markdown link [name](path) pointing to a file in repo
#   - explicit "Source:" or "Ref:" or "@ref" keyword
#   - frontmatter `type:` matching reference|feedback|user|project (these have
#     implicit provenance documented elsewhere in the entry)
#
# Skipped:
#   - session-journal.md, session-hot.md (ephemeral by design)
#   - MEMORY.md index file (only links, no claims)
#   - Files outside auto-memory directory
#   - When SAVIA_VERIFIED_MEMORY_DISABLED=true (escape hatch)

# Profile gate — only standard/strict tiers enforce.
LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
[[ -f "$LIB_DIR/profile-gate.sh" ]] && source "$LIB_DIR/profile-gate.sh" && profile_gate "standard"

# Read tool call JSON.
INPUT=$(timeout 2 cat 2>/dev/null) || true
[[ -z "$INPUT" ]] && exit 0

# Sin un jq de confianza no se sabe si el destino es la memoria: si la entrada la menciona, fallo cerrado.
if ! savia_jq_ok; then
  case "$INPUT" in
    *"/memory/"*) echo "BLOQUEADO [memory-verified-gate]: jq no disponible en un directorio de confianza; no se puede evaluar." >&2; exit 2 ;;
    *) exit 0 ;;
  esac
fi

# Entrada que no es JSON válido: si menciona la memoria, fallo cerrado (paridad con
# block-gitignored-references). Antes `jq … || exit 0` dejaba pasar la entrada rota.
if ! printf '%s' "$INPUT" | jq empty >/dev/null 2>&1; then
  case "$INPUT" in
    *"/memory/"*) echo "BLOQUEADO [memory-verified-gate]: entrada del hook malformada; no se puede evaluar." >&2; exit 2 ;;
    *) exit 0 ;;
  esac
fi

TOOL=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null) || exit 0
[[ "$TOOL" != "Write" ]] && exit 0

FILE=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null) || exit 0
CONTENT=$(printf '%s' "$INPUT" | jq -r '.tool_input.content // empty' 2>/dev/null) || exit 0

# Only enforce on auto-memory writes, de cualquier proyecto: antes solo se casaba el slug literal de una
# instalación y la memoria de los demás proyectos quedaba sin exigencia de cita (revisión r1 #1698, P2-1).
case "$FILE" in
  */.claude/projects/*/memory/*) ;;
  *) exit 0 ;;
esac

# Skip ephemeral / index files.
basename=$(basename "$FILE")
case "$basename" in
  MEMORY.md|session-journal.md|session-hot.md|session-summary.md) exit 0 ;;
esac

# Escape hatch.
[[ "${SAVIA_VERIFIED_MEMORY_DISABLED:-false}" == "true" ]] && exit 0

# Citation pattern detection — at least ONE of:
has_citation=0

# 1. file:path[:line] reference
echo "$CONTENT" | grep -qE '\b[a-zA-Z0-9_/-]+\.(sh|py|md|ts|js|tsx|jsx|yaml|yml|json|bats|toml|tf)(\b|:[0-9]+\b)' && has_citation=1

# 2. Markdown link to repo path
[[ "$has_citation" -eq 0 ]] && echo "$CONTENT" | grep -qE '\[[^]]+\]\([^)]*\.[a-zA-Z0-9]+\)' && has_citation=1

# 3. explicit Source/Ref keyword (case-insensitive)
[[ "$has_citation" -eq 0 ]] && echo "$CONTENT" | grep -qiE '(^|\n)[[:space:]]*(source|ref|see|@ref|reference)[[:space:]]*:' && has_citation=1

# 4. frontmatter type: reference|feedback|user|project (implicit provenance)
[[ "$has_citation" -eq 0 ]] && echo "$CONTENT" | head -10 | grep -qE '^type:[[:space:]]*(reference|feedback|user|project)' && has_citation=1
# 4b. Formato actual de memoria: `type:` anidado (p. ej. bajo `metadata:`) dentro del bloque de
# frontmatter que abre la primera línea `---`. Solo cuenta dentro de ese bloque, no en el cuerpo
# (revisión r1-son #1698, P1-1: el gate ampliado bloqueaba 20 de 61 memorias reales). awk y grep leen
# toda la entrada (sin exit ni -q) para que pipefail no convierta un SIGPIPE en «sin cita».
# Las líneas del bloque solo se emiten al llegar su `---` de cierre: un bloque sin cerrar no es
# frontmatter (revisión r1-son #1698 sobre a4e1ae65b, P2-1).
[[ "$has_citation" -eq 0 ]] && printf '%s\n' "$CONTENT" \
  | awk 'NR==1 { inb = ($0 ~ /^---[[:space:]]*$/); next } inb && /^---[[:space:]]*$/ { inb = 0; printf "%s", buf } inb { buf = buf $0 "\n" }' \
  | grep -E '^[[:space:]]*type:[[:space:]]*["'"'"']?(reference|feedback|user|project)["'"'"']?[[:space:]]*$' >/dev/null && has_citation=1

# 5. URL reference (https://, github.com/, etc.)
[[ "$has_citation" -eq 0 ]] && echo "$CONTENT" | grep -qE 'https?://[a-zA-Z0-9.-]+' && has_citation=1

if [[ "$has_citation" -eq 0 ]]; then
  cat >&2 <<EOF
[BLOCKED] memory-verified-gate (SE-072): write to $basename rejected.

Auto-memory writes must include a citation pattern proving provenance.
Add ONE of:
  - File reference:   path/to/file.sh:42
  - Markdown link:    [name](path/to/file.md)
  - Keyword line:     Source: <where> | Ref: <where> | See: <where>
  - URL:              https://...
  - Frontmatter:      type: reference|feedback|user|project

Why: SE-072 Verified Memory axiom — "No Execution, No Memory". Memory must
reflect verified facts, not draft thinking.

Escape hatch (last resort): SAVIA_VERIFIED_MEMORY_DISABLED=true bash ...
EOF
  exit 2
fi

exit 0
