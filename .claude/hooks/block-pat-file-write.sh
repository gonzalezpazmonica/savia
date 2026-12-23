#!/usr/bin/env bash
set -uo pipefail
# Binarios solo de directorios del sistema no escribibles (barrido-rutas 3): un jq o un python3
# plantado delante en PATH salía 0 sin escribir nada y el guard leía «nada que evaluar». Sin la
# librería no se puede garantizar: fallo cerrado.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/safe-env.sh" 2>/dev/null || { echo "BLOQUEADO [block-pat-file-write]: falta lib/safe-env.sh; no se puede evaluar." >&2; exit 2; }
savia_safe_path
# tren-final: de main (tren A) "\" como separador; de la 1837 (tren B) inspección de contenido, excepciones por componente y --path sin valor;
# de la 1838 (tren C) binarios de confianza, puerta sin jq e ignore de git aislado. Sin python3 el contenido se escanea en crudo.
# block-pat-file-write.sh — SPEC-SE-036 Slice 3: PreToolUse hook — bloquea writes a paths PAT/token/secret
# Hook: PreToolUse matcher Write|Edit
# Master switch: SAVIA_PAT_BLOCK=off desactiva; cualquier otro valor (o ninguno) deja el guard activo.
# Ref: docs/rules/domain/savia-enterprise/agent-jwt-mint.md
# Ref: CLAUDE.md Rule #1
# aud3: rutas resueltas (enlaces y ../) antes de clasificar, excepciones por componente completo,
# confirmación positiva de git dentro del repo y fail-closed ante entrada ilegible o python3 ausente.

# aud2 (auditoría 2026-12-11): además del nombre se inspecciona el CONTENIDO escrito
# (content / new_string / text) en busca de credenciales. Sin dependencia de jq.

# ── Master switch ─────────────────────────────────────────────────────────────
# Solo el literal "off" desactiva (aud3 P2 #7): un valor inesperado no apaga la protección.
if [[ "${SAVIA_PAT_BLOCK:-on}" == "off" ]]; then
  exit 0
fi

# ── Lectura sin jq ────────────────────────────────────────────────────────────
# _literal_path JSON → imprime la ruta; rc 1 salvo que la entrada sea un objeto JSON bien formado, sin
# escapes en las claves y con una sola clave de ruta cuyo valor es un texto sin escapes. No decodifica:
# un «\u006f» escondería «token» (tren c 2026-12-22, r1 P2-1). Fuera de las cadenas no hay comillas,
# así que grep -o trocea un JSON válido cadena a cadena.
_literal_path() {
  local flat str='"([^"\\]|\\.)*"' key='"(file_path|filePath|path)"[[:space:]]*:' keys routes
  flat=$(printf '%s' "$1" | tr '\n\r\t' '   ')
  # Estructura: cadenas → @, escalares → #, y se pliegan objetos y listas hasta que quede un valor.
  # El programa de sed es literal (repite $str): el lint prohíbe interpolar en él (clase L4-sed).
  printf '%s\n' "$flat" | sed -E 's/[@#]/!/g; s/"([^"\\]|\\.)*"/@/g
    s/true|false|null|-?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?/#/g
    :a
    s/\{ *(@ *: *[@#]( *, *@ *: *[@#])*)? *\}/#/; ta
    s/\[ *([@#]( *, *[@#])*)? *\]/#/; ta' | grep -qE '^ *# *$' || return 1
  [[ "$flat" =~ ^\ *\{ ]] || return 1
  keys=$(printf '%s\n' "$flat" | grep -oE "$str([[:space:]]*:)?" | grep -E ':$')
  [[ "$keys" != *\\* ]] || return 1
  [[ "$(printf '%s\n' "$keys" | grep -cE "^$key\$")" == 1 ]] || return 1
  routes=$(printf '%s\n' "$flat" | grep -oE "$key"'[[:space:]]*"[^"\\]+"[[:space:]]*[,}]') || return 1
  printf '%s' "$routes" | sed -E 's/^"[^"]*"[[:space:]]*:[[:space:]]*"([^"]*)".*$/\1/'
}

# ── Parse input ───────────────────────────────────────────────────────────────
# Hook input arrives as JSON on stdin OR via --path CLI argument (tests).
INPUT_PATH=""
CLI_PATH=""
INPUT_CONTENT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --path)
      [[ $# -lt 2 ]] && { echo "BLOQUEADO [pat-file-write]: --path exige un valor." >&2; exit 2; }
      CLI_PATH="$2"; shift 2 ;;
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
  if ! INPUT=$(timeout 3 cat 2>/dev/null); then
    fail_closed "no se pudo leer la entrada del hook; no se puede evaluar"
  fi
  # Entrada vacía: nada que evaluar. Entrada no vacía: o se evalúa o se bloquea (aud3 P2 #6).
  # Sin un jq de confianza: si la entrada nombra un PAT, token o secreto, fallo cerrado. «pat» solo como
  # palabra (no letra a ambos lados): antes casaba en la clave «file_path» y bloqueaba todo Write/Edit
  # (revisión r1 #1698, P2-3). Si no lo nombra, solo se evalúa una ruta literal simple; lo demás bloquea.
  if [[ -n "$INPUT" ]] && ! savia_jq_ok; then
    if grep -qiE '(^|[^a-z])pat([^a-z]|$)|token|secret' < <(printf '%s' "$INPUT") \
      || ! INPUT_PATH=$(_literal_path "$INPUT"); then
      echo "BLOQUEADO [block-pat-file-write]: jq no disponible en un directorio de confianza; no se puede evaluar." >&2
      exit 2
    fi
  fi
  if [[ -n "$INPUT" ]] && ! command -v python3 &>/dev/null; then
    savia_jq_ok && ! INPUT_PATH=$(_literal_path "$INPUT") && fail_closed "no se pudo evaluar la entrada (python3 ausente)"
    # Sin python3 no se decodifica el JSON: el contenido se busca en la entrada cruda.
    INPUT_CONTENT=$(printf '%s' "$INPUT" | sed -E 's/\\[nrt"\\\/]/ /g')
  elif [[ -n "$INPUT" ]]; then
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
if ti is None or ti is False:
    ti = {}
if not isinstance(ti, dict):
    print("INVALID"); sys.exit(0)
for k in ("file_path", "filePath", "path"):
    v = ti.get(k)
    if v is not None and v is not False:
        if not isinstance(v, str):
            print("INVALID"); sys.exit(0)
        break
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
    [[ "$FIRST" == "INVALID" ]] && fail_closed "entrada del hook malformada (JSON no valido): no se puede comprobar la ruta"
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

# ── Ruta canonica (aud2 r3 + aud3) ────────────────────────────────────────────
# Una sola vez, antes de gitignore, nombre y exencion de contenido: expande `~` y
# resuelve `..`, `.`, `//` y symlinks contra la raiz del proyecto. RESOLVED es la
# ruta absoluta; CHECK_PATH es relativa a la raiz si queda dentro (asi un tests/
# del padre de la raiz no exime). Si no se puede resolver, bloquea.
_path="${INPUT_PATH//\\//}"
if [[ "$_path" == "~" || "$_path" == "~/"* ]]; then
  _path="${HOME}${_path#\~}"
fi
_ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || true)}"
_ROOT=$(realpath -m -- "${_ROOT:-.}" 2>/dev/null) || fail_closed "no se pudo resolver la raíz del proyecto"
[[ "$_path" == /* ]] || _path="$_ROOT/$_path"
if ! RESOLVED=$(realpath -m -- "$_path" 2>/dev/null) || [[ -z "$RESOLVED" ]]; then
  fail_closed "no se pudo resolver la ruta '${INPUT_PATH}'"
fi
CHECK_PATH="$RESOLVED"
[[ "$RESOLVED" == "${_ROOT%/}"/* ]] && CHECK_PATH="${RESOLVED#"${_ROOT%/}"/}"

# Ancestro existente más cercano (git -C necesita un directorio real)
ANC="$(dirname "$RESOLVED")"
while [[ ! -d "$ANC" && "$ANC" != "/" ]]; do
  ANC="$(dirname "$ANC")"
done
TOP=""
if command -v git &>/dev/null; then
  # Sin GIT_* heredadas: un GIT_COMMON_DIR roto dejaba TOP vacío y un docs/ superior eximía.
  TOP="$( (for _v in $(compgen -e GIT_); do unset "$_v"; done; git -C "$ANC" rev-parse --show-toplevel) 2>/dev/null || true)"
fi

# Componentes sobre los que se evalúan las excepciones: relativos al repo si está dentro;
# la ruta resuelta completa si no.
CLASS_PATH="$RESOLVED"
if [[ -n "$TOP" && "$RESOLVED" == "$TOP"/* ]]; then
  CLASS_PATH="${RESOLVED#"$TOP"/}"
fi

_has_component() {  # _has_component RUTA nombre... — componente completo, sin distinguir mayúsculas
  local p="${1,,}" c comp; shift
  local IFS='/'
  for comp in $p; do
    for c in "$@"; do
      [[ "$comp" == "$c" ]] && return 0
    done
  done
  return 1
}

# ── Exceptions: test files and docs are always allowed (por componente completo) ──
_is_exception() {
  local base="${CLASS_PATH##*/}"
  base="${base,,}"
  _has_component "$CLASS_PATH" tests docs && return 0
  [[ "$base" == test-* || "$base" == *.bats ]] && return 0
  return 1
}

# ── Check .gitignore ──────────────────────────────────────────────────────────
# Dentro de un repo manda git, y solo su propio ignore (savia_git_repo_state: sin configuración global
# ni GIT_*; tren c r1 P2-1). Solo «fuera de repo» (o sin git) cae a los directorios de credenciales
# conocidos (por componente completo); cualquier error de git no exime.
_is_gitignored() {
  case "$(savia_git_repo_state "$ANC" "$RESOLVED")" in
    ignored) return 0 ;;
    norepo|nogit) ;;
    *) return 1 ;;
  esac
  local base="${RESOLVED##*/}"
  base="${base,,}"
  _has_component "$RESOLVED" .savia .azure .secrets secrets && return 0
  [[ "$base" == pm-config.local* ]] && return 0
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
  # Sin tubería: con pipefail, grep -q cerraba al acertar, printf moría por SIGPIPE y un contenido de
  # más de 64 KB con la credencial al principio pasaba.
  grep -Eq "$_CONTENT_CRED_RE" < <(printf '%s' "$content")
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
if _is_gitignored; then
  exit 0
fi

# Check for sensitive filename patterns (ruta original y ruta resuelta), con sus
# excepciones de nombre (tests/docs)
if ! _is_exception && { _is_sensitive_path "$INPUT_PATH" || _is_sensitive_path "$RESOLVED"; }; then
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
