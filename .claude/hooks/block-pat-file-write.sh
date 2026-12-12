#!/usr/bin/env bash
set -uo pipefail
# block-pat-file-write.sh — SPEC-SE-036 Slice 3: PreToolUse hook — bloquea writes a paths PAT/token/secret
# Hook: PreToolUse matcher Write|Edit
# Master switch: SAVIA_PAT_BLOCK=on|off (default on — es seguridad, no opt-in)
# Ref: docs/rules/domain/savia-enterprise/agent-jwt-mint.md
# Ref: CLAUDE.md Rule #1
#
# Auditoría externa 2026-12-11: además del nombre del fichero se inspecciona el
# CONTENIDO escrito (content / new_string / text) en busca de credenciales, y el
# guard falla cerrado si la entrada no es evaluable (JSON roto, sin python3, o
# contenido sin ruta). Sin dependencia de jq.

# ── Master switch ─────────────────────────────────────────────────────────────
SAVIA_PAT_BLOCK="${SAVIA_PAT_BLOCK:-on}"
if [[ "$SAVIA_PAT_BLOCK" != "on" ]]; then
  exit 0
fi

# ── Parse input ───────────────────────────────────────────────────────────────
# Hook input arrives as JSON on stdin OR via --path CLI argument (tests).
INPUT_PATH=""
CLI_PATH=""
INPUT_CONTENT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --path) CLI_PATH="$2"; shift 2 ;;
    *) shift ;;
  esac
done

fail_closed() {
  echo "BLOCK [SPEC-SE-036 Slice 3]: $1 (fail-closed)." >&2
  echo "  Bypass: SAVIA_PAT_BLOCK=off (temporal — reactivar tras resolver el bloqueante)." >&2
  exit 2
}

if [[ -n "$CLI_PATH" ]]; then
  INPUT_PATH="$CLI_PATH"
else
  INPUT=""
  if INPUT=$(timeout 3 cat 2>/dev/null); then
    :
  fi
  if [[ -n "${INPUT//[[:space:]]/}" ]]; then
    # Output: line 1 = PATH=<path>, line 2 = HASCONTENT=0|1, rest = written content.
    # INVALID when the input is not a JSON object.
    PARSED=$(printf '%s' "$INPUT" | python3 -c '
import json, sys
try:
    d = json.loads(sys.stdin.read())
except Exception:
    print("INVALID"); sys.exit(0)
if not isinstance(d, dict):
    print("INVALID"); sys.exit(0)
ti = d.get("tool_input")
if not isinstance(ti, dict):
    ti = {}
path = ""
for k in ("file_path", "filePath", "path"):
    v = ti.get(k)
    if isinstance(v, str) and v:
        path = v
        break
parts = []
for k in ("content", "new_string", "text", "new_source"):
    v = ti.get(k)
    if isinstance(v, str):
        parts.append(v)
edits = ti.get("edits")
if isinstance(edits, list):
    for e in edits:
        if isinstance(e, dict) and isinstance(e.get("new_string"), str):
            parts.append(e["new_string"])
print("PATH=" + path.replace("\n", " "))
print("HASCONTENT=" + ("1" if parts else "0"))
sys.stdout.write("\n".join(parts))
' 2>/dev/null) || fail_closed "no se pudo evaluar la entrada (python3 ausente o error)"
    FIRST=$(printf '%s\n' "$PARSED" | sed -n 1p)
    [[ "$FIRST" == "INVALID" ]] && fail_closed "entrada JSON no valida: no se puede comprobar la ruta"
    INPUT_PATH="${FIRST#PATH=}"
    HASCONTENT=$(printf '%s\n' "$PARSED" | sed -n 2p)
    INPUT_CONTENT=$(printf '%s\n' "$PARSED" | sed -n '3,$p')
    if [[ -z "$INPUT_PATH" && "$HASCONTENT" == "HASCONTENT=1" ]]; then
      fail_closed "escritura con contenido pero sin ruta evaluable"
    fi
  fi
fi

# No path → nothing to check
if [[ -z "$INPUT_PATH" ]]; then
  exit 0
fi

# ── Ruta canonica (revision r3) ───────────────────────────────────────────────
# Una sola vez, antes de gitignore, nombre y exencion de contenido: resuelve
# `..`, `.`, `//` y symlinks contra la raiz del proyecto. ABS_PATH es la ruta
# absoluta (para git); CHECK_PATH es relativa a la raiz si queda dentro (asi un
# tests/ del padre de la raiz no exime) o absoluta si queda fuera. Sin python3
# o ante error se conserva la ruta tal cual, salvo que lleve `..`: bloquea.
_ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || true)}"
ABS_PATH="$INPUT_PATH"
CHECK_PATH="$INPUT_PATH"
if CANON=$(printf '%s' "$INPUT_PATH" | python3 -c '
import os, sys
p = sys.stdin.read()
root = os.path.realpath(sys.argv[1]) if sys.argv[1] else os.getcwd()
full = os.path.realpath(p if os.path.isabs(p) else os.path.join(root, p))
rel = full
if full == root or full.startswith(root.rstrip("/") + "/"):
    rel = os.path.relpath(full, root)
print(full)
print(rel)
' "$_ROOT" 2>/dev/null) && [[ -n "$CANON" ]]; then
  ABS_PATH=$(printf '%s\n' "$CANON" | sed -n 1p)
  CHECK_PATH=$(printf '%s\n' "$CANON" | sed -n 2p)
elif [[ "/$INPUT_PATH/" == */../* ]]; then
  fail_closed "no se pudo normalizar una ruta con '..'"
fi

# ── Exceptions: test files and docs are always allowed ───────────────────────
_is_exception() {
  local path="$1"
  # Normalize
  local lower
  lower="$(printf '%s' "$path" | tr '[:upper:]' '[:lower:]')"
  # tests/ directory — any path containing /tests/
  case "$lower" in
    *tests/*) return 0 ;;
    *test-*)  return 0 ;;
    *.bats)   return 0 ;;
  esac
  # docs/ directory
  case "$lower" in
    *docs/*) return 0 ;;
  esac
  # scripts/*.bats test files
  case "$lower" in
    */scripts/*.bats) return 0 ;;
  esac
  return 1
}

# ── Check .gitignore ──────────────────────────────────────────────────────────
_is_gitignored() {
  local path="$1"
  # Use git check-ignore if available and inside a git repo
  if command -v git &>/dev/null; then
    if git -C "$(dirname "$path" 2>/dev/null || echo .)" check-ignore -q "$path" 2>/dev/null; then
      return 0
    fi
    # Also check common gitignored patterns from workspace root
    # rc 0 = ignorado; rc 1 = dentro del repo y NO ignorado (git manda, la copia
    # lexical de abajo no puede eximir una ruta versionada como docs/secrets/x.md);
    # otro rc (128: fuera del repo o sin repo) = usar la copia lexical.
    git check-ignore -q "$path" 2>/dev/null
    case $? in
      0) return 0 ;;
      1) return 1 ;;
    esac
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

# ── Credential-shaped content ─────────────────────────────────────────────────
# Azure DevOps PAT (52 chars base32), GitHub tokens, AWS access key, PEM key header.
_CONTENT_CRED_RE='(^|[^A-Za-z0-9])[a-z2-7]{52}([^A-Za-z0-9]|$)|gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIV'"ATE KEY-----"
_content_has_credential() {
  local content="$1"
  [[ -z "$content" ]] && return 1
  printf '%s' "$content" | grep -Eq "$_CONTENT_CRED_RE"
}

# Exception de contenido, estrecha: solo tests/ y *.bats pueden llevar valores
# de ejemplo. Las excepciones de NOMBRE (docs/, *test-*) no aplican al contenido:
# docs/ es publico y *test-* casa con latest-notes.txt o contest-x.md.
_is_content_exempt() {
  local p="$1" root lower
  # Las rutas llegan absolutas: relativizar a la raiz del proyecto para que solo
  # el tests/ de la raiz (no docs/tests/) quede eximido.
  root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || true)}"
  if [[ -n "$root" ]]; then
    p="${p#"${root%/}"/}"
  fi
  case "$p" in
    tests/*|*.bats) return 0 ;;
  esac
  return 1
}

# ── Main logic ────────────────────────────────────────────────────────────────

# Exception: gitignored paths allowed (credentials live there by design)
if _is_gitignored "$ABS_PATH"; then
  exit 0
fi

# Check for sensitive filename patterns (con sus excepciones de nombre)
if ! _is_exception "$CHECK_PATH" && _is_sensitive_path "$CHECK_PATH"; then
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

# Check the written content for credential-shaped strings
if ! _is_content_exempt "$CHECK_PATH" && _content_has_credential "$INPUT_CONTENT"; then
  cat >&2 <<EOF
BLOCK [SPEC-SE-036 Slice 3]: credential-shaped content in a versioned path rejected.
  Path  : ${INPUT_PATH}
  Rule  : CLAUDE.md Rule #1 — NUNCA hardcodear credenciales; usa \$(cat \$PAT_FILE) o el vault.
  Bypass: SAVIA_PAT_BLOCK=off (temporal — reactivar tras resolver el bloqueante).
EOF
  exit 2
fi

exit 0
