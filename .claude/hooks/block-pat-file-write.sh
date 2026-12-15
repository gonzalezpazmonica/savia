#!/usr/bin/env bash
set -uo pipefail
# block-pat-file-write.sh — SPEC-SE-036 Slice 3: PreToolUse hook — bloquea writes a paths PAT/token/secret
# Hook: PreToolUse matcher Write|Edit
# Master switch: SAVIA_PAT_BLOCK=on|off (default on — es seguridad, no opt-in)
# Ref: docs/rules/domain/savia-enterprise/agent-jwt-mint.md
# Ref: CLAUDE.md Rule #1

# ── Master switch ─────────────────────────────────────────────────────────────
# Solo el valor explícito "off" desactiva la protección; cualquier otro valor (vacío, 0, no, false…)
# deja el guard activo (fail-closed).
if [[ "${SAVIA_PAT_BLOCK:-on}" == "off" ]]; then
  exit 0
fi

# ── Parse input ───────────────────────────────────────────────────────────────
# Hook input arrives as JSON on stdin OR via --path CLI argument (tests).
INPUT_PATH=""
CLI_PATH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --path) CLI_PATH="$2"; shift 2 ;;
    *) shift ;;
  esac
done

if [[ -n "$CLI_PATH" ]]; then
  INPUT_PATH="$CLI_PATH"
else
  # Read JSON from stdin, extract file_path
  INPUT=""
  if INPUT=$(timeout 3 cat 2>/dev/null); then
    :
  fi
  if [[ -n "${INPUT//[[:space:]]/}" ]]; then
    # Entrada presente: debe ser analizable. Sin jq o con JSON inválido se deniega.
    if ! command -v jq &>/dev/null; then
      echo "BLOCK [SPEC-SE-036 Slice 3]: jq no disponible, no se puede evaluar la entrada." >&2
      exit 2
    fi
    INPUT_PATH=$(printf '%s' "$INPUT" | jq -r '
      .tool_input.file_path //
      .tool_input.filePath //
      .tool_input.path //
      empty' 2>/dev/null) || {
      echo "BLOCK [SPEC-SE-036 Slice 3]: entrada del hook no analizable (JSON inválido)." >&2
      exit 2
    }
    HOOK_CWD=$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null) || HOOK_CWD=""
    HOOK_TOOL=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null) || HOOK_TOOL=""
  fi
fi

# No path → nothing to check
# Una herramienta de escritura sin ruta evaluable no se da por inocua (fail-closed).
if [[ -z "$INPUT_PATH" ]]; then
  case "${HOOK_TOOL:-}" in
    Write|Edit|MultiEdit)
      echo "BLOCK [SPEC-SE-036 Slice 3]: ${HOOK_TOOL} sin ruta evaluable." >&2
      exit 2 ;;
  esac
  exit 0
fi

# ── Canonicalización (AUD3) ───────────────────────────────────────────────────
# Las excepciones y el gitignore se evalúan sobre el destino REAL: relativo al cwd, sin componentes
# "..", y con los enlaces simbólicos resueltos. La ruta original solo se usa para el mensaje.
_canonical() {
  local p="$1"
  [[ "$p" == "~"* ]] && p="${HOME}${p#\~}"
  [[ "$p" == /* ]] || p="${HOOK_CWD:-$PWD}/$p"
  realpath -m -- "$p" 2>/dev/null
}

# ── Exceptions: test files and docs are always allowed ───────────────────────
# Se aplican a componentes completos de la ruta canónica, no a subcadenas (attests/ no es tests/).
_is_exception() {
  local path="$1"
  local base rel top d
  base="$(printf '%s' "${path##*/}" | tr '[:upper:]' '[:lower:]')"
  # tests/ y docs/ se evalúan relativos a la raíz del repo del destino: un ancestro del workspace
  # llamado docs o tests (p. ej. ~/docs/repo) no exime. Fuera de un repo no hay carpeta exenta.
  d="$(dirname "$path")"
  while [[ ! -d "$d" && "$d" != "/" ]]; do d="$(dirname "$d")"; done
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || top=""
  if [[ -n "$top" ]]; then
    top="$(realpath -m -- "$top" 2>/dev/null)" || top=""
  fi
  if [[ -n "$top" && "$path" == "$top"/* ]]; then
    rel="$(printf '%s' "${path#"$top"/}" | tr '[:upper:]' '[:lower:]')"
    case "/$rel" in
      */tests/*|*/docs/*) return 0 ;;
    esac
  fi
  case "$base" in
    test-*|*.bats) return 0 ;;
  esac
  return 1
}

# ── Check .gitignore ──────────────────────────────────────────────────────────
_is_gitignored() {
  local path="$1"
  # Use git check-ignore if available and inside a git repo
  # Se consulta el repositorio DEL DESTINO (ancestro existente más cercano), no el del cwd.
  if command -v git &>/dev/null; then
    local d
    d="$(dirname "$path")"
    while [[ ! -d "$d" && "$d" != "/" ]]; do d="$(dirname "$d")"; done
    if git -C "$d" check-ignore -q "$path" 2>/dev/null; then
      return 0
    fi
  fi
  # Fallback: check if path is under known gitignored dirs
  local lower
  lower="$(printf '%s' "$path" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    */\.savia/*|~/.savia/*) return 0 ;;
    */\.azure/*|~/.azure/*) return 0 ;;
    */.secrets/*|*/secrets/*) return 0 ;;
    */pm-config.local*) return 0 ;;
  esac
  return 1
}

# ── Sensitive path detection ──────────────────────────────────────────────────
_is_sensitive_path() {
  local path="$1"
  local basename
  basename="$(basename "$path" | tr '[:upper:]' '[:lower:]')"
  local lower
  lower="$(printf '%s' "$path" | tr '[:upper:]' '[:lower:]')"

  # Match "pat" in filename — ONLY as a credential token, not a substring:
  # `*pat*` false-positives on `parallel-dispatch.sh`, `compat*.sh`,
  # `patched.sh`. Match `pat`, `pat.*`, `*-pat`, `*_pat` (and dotted variants).
  # Token rule: `pat` delimited by start/end or - _ . on both sides
  # (my-pat-file.txt, secrets_pat, pat.txt) — never a substring (compat, patched).
  if [[ "$basename" =~ (^|[-_.])pat([-_.]|$) ]]; then
    return 0
  fi
  # Match "pat" in path component (e.g. /azure/devops-pat)
  case "$lower" in
    *-pat|*-pat.*|*/pat|*/pat.*|*_pat|*_pat.*) return 0 ;;
  esac
  # Match "token" or "secret" in basename (credential-type names)
  case "$basename" in
    *token*|*secret*) return 0 ;;
  esac
  return 1
}

# ── Main logic ────────────────────────────────────────────────────────────────

REAL_PATH="$(_canonical "$INPUT_PATH")" || REAL_PATH=""
if [[ -z "$REAL_PATH" ]]; then
  echo "BLOCK [SPEC-SE-036 Slice 3]: no se pudo resolver la ruta '${INPUT_PATH}'." >&2
  exit 2
fi

# Sensible si lo es la ruta pedida o el destino real (un enlace con nombre inocente no lo oculta).
_sensitive=0
if _is_sensitive_path "$REAL_PATH" || _is_sensitive_path "$INPUT_PATH"; then _sensitive=1; fi

if (( _sensitive )); then
  # Exception: test/docs paths always allowed (sobre el destino real)
  if _is_exception "$REAL_PATH"; then
    exit 0
  fi
  # Exception: gitignored paths allowed (credentials live there by design)
  if _is_gitignored "$REAL_PATH"; then
    exit 0
  fi
fi

# Check for sensitive filename patterns
if (( _sensitive )); then
  cat >&2 <<EOF
BLOCK [SPEC-SE-036 Slice 3]: write to sensitive credential path rejected.
  Path  : ${INPUT_PATH}
  Rule  : CLAUDE.md Rule #1 — NUNCA hardcodear credenciales en paths versionados.
  Fix   : Store credentials in SAVIA_AGENT_API_KEY env var (off-repo vault).
          Use: bash scripts/jwt-mint.sh --key-stdin --scope <scope> to get a JWT.
  Bypass: SAVIA_PAT_BLOCK=off (temporal — reactivar tras resolver el bloqueante).
EOF
  exit 2
fi

exit 0
