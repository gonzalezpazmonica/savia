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
# Blocks Write to the Claude Code auto-memory (<config>/projects/<proyecto>/memory/*.md)
# unless the content includes a citation pattern proving provenance:
#   - file:path[:line] reference (e.g. scripts/foo.sh:42)
#   - Markdown link [name](path) pointing to a file in repo
#   - explicit "Source:" or "Ref:" or "@ref" keyword
#   - frontmatter `type:` matching reference|feedback|user|project (these have
#     implicit provenance documented elsewhere in the entry), también anidado
#     bajo `metadata:` como en el formato actual de la auto-memoria
#
# Raíces de memoria (P1-4: nada cableado a una persona ni a una instalación):
#   - cualquier `*/.claude/projects/*/memory/` (configuración por defecto de Claude Code);
#   - ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/memory/, con <slug> = la ruta del
#     proyecto (CLAUDE_PROJECT_DIR y la raíz del checkout principal si es un worktree) con
#     todo carácter no alfanumérico cambiado por `-`, como hace Claude Code;
#   - SAVIA_AUTO_MEMORY_DIR, si está definida.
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

# Only enforce on auto-memory writes. Las raíces salen del entorno y del repo (P1-4).
_slug() { printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'; }
_cfg="${CLAUDE_CONFIG_DIR:-${HOME:-/nonexistent}/.claude}"
_cfg="${_cfg%/}"
MEM_ROOTS=()
[[ -n "${SAVIA_AUTO_MEMORY_DIR:-}" ]] && MEM_ROOTS+=("${SAVIA_AUTO_MEMORY_DIR%/}/")
_proj="${CLAUDE_PROJECT_DIR:-}"
_main=""
if _common=$(git -C "${_proj:-$PWD}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
  _main="${_common%/.git}"
fi
for _p in "$_proj" "$_main"; do
  [[ -n "$_p" && "$_p" == /* ]] && MEM_ROOTS+=("$_cfg/projects/$(_slug "${_p%/}")/memory/")
done
_is_mem=0
case "$FILE" in
  */.claude/projects/*/memory/*) _is_mem=1 ;;
esac
for _r in "${MEM_ROOTS[@]}"; do
  [[ "$FILE" == "$_r"* ]] && _is_mem=1
done
[[ "$_is_mem" -eq 1 ]] || exit 0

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
grep -qE '\b[a-zA-Z0-9_/-]+\.(sh|py|md|ts|js|tsx|jsx|yaml|yml|json|bats|toml|tf)(\b|:[0-9]+\b)' < <(echo "$CONTENT") && has_citation=1

# 2. Markdown link to repo path
[[ "$has_citation" -eq 0 ]] && grep -qE '\[[^]]+\]\([^)]*\.[a-zA-Z0-9]+\)' < <(echo "$CONTENT") && has_citation=1

# 3. explicit Source/Ref keyword (case-insensitive)
[[ "$has_citation" -eq 0 ]] && grep -qiE '(^|\n)[[:space:]]*(source|ref|see|@ref|reference)[[:space:]]*:' < <(echo "$CONTENT") && has_citation=1

# 4. frontmatter type: reference|feedback|user|project (implicit provenance)
#    (top-level o anidado bajo `metadata:`, formato actual de la auto-memoria)
#    Solo dentro del bloque `---…---` inicial y cerrado: un `type:` sangrado en el
#    cuerpo (lista, bloque de código) no es procedencia (HOLD P2-4).
_frontmatter() {
  awk 'NR==1 { sub(/\r$/, ""); if ($0 != "---") exit; next }
       { sub(/\r$/, "") }
       $0 == "---" { closed = 1; exit }
       { buf = buf $0 "\n" }
       END { if (closed) printf "%s", buf }'
}
# Sustitución de procesos: `head` y awk cortan antes de tiempo y pipefail lo leía como «sin cita».
[[ "$has_citation" -eq 0 ]] && grep -E '^([[:space:]]+)?type:[[:space:]]*(reference|feedback|user|project)' < <(printf '%s\n' "$CONTENT" | head -40 | _frontmatter) >/dev/null && has_citation=1

# 5. URL reference (https://, github.com/, etc.)
[[ "$has_citation" -eq 0 ]] && grep -qE 'https?://[a-zA-Z0-9.-]+' < <(echo "$CONTENT") && has_citation=1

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
