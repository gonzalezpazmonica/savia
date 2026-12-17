#!/usr/bin/env bash
set -uo pipefail
# pr-summary-gate.sh — Bloquea gh pr create si .pr-summary.md no pasa revision LLM
# Ref: docs/rules/domain/pr-natural-language-summary.md
# Hook type: command (PreToolUse, matcher: Bash(gh pr create*))
# Exits: 0 = ok (o skip), 2 = blocked
# Red acotada: conexion <= 3s y respuesta <= PR_SUMMARY_LLM_TIMEOUT (90s por
# defecto, entero 1-90: sin datos de latencia del proxy no se acorta el plazo del
# modelo). FALLO CERRADO (aud14-stop-gates): sin curl, sin conexion, sin respuesta,
# respuesta no parseable o "ok" no booleano, el gate BLOQUEA (exit 2): sin revision
# LLM valida no hay evidencia de que el resumen sea adecuado. Tambien bloquea una
# seccion narrativa vacia. Reintenta cuando el proxy vuelva a responder.

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  source "$LIB_DIR/profile-gate.sh" && profile_gate "standard"
fi

ROOT="${CLAUDE_PROJECT_DIR:-.}"
SUMMARY_FILE="$ROOT/.pr-summary.md"
PROXY_URL="${ANTHROPIC_BASE_URL:-https://api.anthropic.com}"
LLM_TIMEOUT="${PR_SUMMARY_LLM_TIMEOUT:-90}"
if ! [[ "$LLM_TIMEOUT" =~ ^[0-9]+$ ]] || (( LLM_TIMEOUT < 1 || LLM_TIMEOUT > 90 )); then
  LLM_TIMEOUT=90
fi

# ── 0. Solo actuar en gh pr create ────────────────────────────────────────
# Entrada por stdin (Claude Code y OpenCode) o variable de respaldo; solo cuenta tool_input.command.
# JSON malformado → bloqueo (fallo cerrado). Sin entrada → «no medido» registrado y salida 0.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-input.sh"
hook_read_command pr-summary-gate; _rc=$?
[[ $_rc -eq 2 ]] && exit 2
[[ $_rc -eq 3 ]] && exit 0
INPUT="$HOOK_COMMAND"
CMD_AT="$HOOK_CMD_AT"
GIT_AT="$HOOK_GIT_AT"
if ! grep -qE "${CMD_AT}([^[:space:]]*/)?gh[[:space:]]+pr[[:space:]]+create([[:space:]]|$)" <<<"$INPUT"; then
  exit 0
fi

# ── 1. Existencia ─────────────────────────────────────────────────────────
if [[ ! -f "$SUMMARY_FILE" ]]; then
  echo "BLOQUEADO: falta .pr-summary.md" >&2
  echo "  Escribe un parrafo en lenguaje natural antes de abrir el PR." >&2
  echo "  Regla: docs/rules/domain/pr-natural-language-summary.md" >&2
  exit 2
fi

# ── 2. Heading canonico ───────────────────────────────────────────────────
if ! python3 -c "
import sys, unicodedata
text = open(sys.argv[1]).read()
def norm(s): return unicodedata.normalize('NFC', s)
expected = norm('## Qu\u00e9 hace este PR (en lenguaje no t\u00e9cnico)')
if expected in norm(text): sys.exit(0)
sys.exit(1)
" "$SUMMARY_FILE" 2>/dev/null; then
  echo "BLOQUEADO: .pr-summary.md no tiene el heading obligatorio." >&2
  printf "  Requerido: '## Qu\u00e9 hace este PR (en lenguaje no t\u00e9cnico)'\n" >&2
  exit 2
fi

# ── 3. Mtime — debe haberse escrito en las ultimas 24h ────────────────────
SUMMARY_AGE=$(( $(date +%s) - $(stat -c %Y "$SUMMARY_FILE") ))
if [[ $SUMMARY_AGE -gt 86400 ]]; then
  HOURS=$(( SUMMARY_AGE / 3600 ))
  echo "BLOQUEADO: .pr-summary.md tiene ${HOURS}h de antiguedad (max 24h)." >&2
  echo "  Actualizalo para reflejar los cambios de este PR." >&2
  exit 2
fi

# ── 4. Revision LLM via proxy ─────────────────────────────────────────────
if ! command -v curl &>/dev/null; then
  echo "BLOQUEADO: curl no disponible — no se puede hacer la revision LLM del resumen." >&2
  echo "  Instala curl y vuelve a ejecutar gh pr create." >&2
  exit 2
fi

# Extraer solo la seccion narrativa (hasta el proximo heading o EOF). Sin seccion
# (heading sin texto debajo) la salida es vacia y el gate bloquea.
SECTION=$(python3 -c "
import sys, re
text = open(sys.argv[1]).read()
m = re.search(r'##\s*Qu[^\n]+\n(.*?)(?=\n##|\Z)', text, re.DOTALL)
print(m.group(1).strip()[:600] if m else '')
" "$SUMMARY_FILE" 2>/dev/null)

if [[ -z "${SECTION//[[:space:]]/}" ]]; then
  echo "BLOQUEADO: la seccion narrativa de .pr-summary.md esta vacia." >&2
  printf "  Escribe el parrafo bajo '## Qu\u00e9 hace este PR (en lenguaje no t\u00e9cnico)'.\n" >&2
  exit 2
fi

# Construir payload — prompt compacto para reducir thinking en modelos locales.
# La seccion viaja por entorno: un fichero fijo en /tmp lo compartian (y se
# pisaban) todas las sesiones concurrentes.
PAYLOAD=$(PR_SUMMARY_SECTION="$SECTION" python3 << 'INNERPY'
import json, os
section = os.environ.get("PR_SUMMARY_SECTION", "")
prompt = (
    "PR summary reviewer. Output ONLY valid JSON, no other text.\n\n"
    "FAILS if text contains: spec IDs (SE-nnn, SPEC-nnn), script/tool names "
    "(hooks, BATS, JSONL, frontmatter, gates, ratchets, tiers), "
    "internal metrics (test counts, score numbers), "
    "implementation details instead of user-facing behavior.\n\n"
    "PASSES if text: explains what changes for the user in plain language, "
    "gives a concrete reason it matters, is readable prose.\n\n"
    "TEXT:\n" + section +
    "\n\nOutput ONLY: {\"ok\": true} or {\"ok\": false, \"reason\": \"brief explanation in Spanish\"}. "
    "No other text."
)
payload = {
    "model": "deepseek/deepseek-v4-flash",
    "max_tokens": 2000,
    "messages": [{"role": "user", "content": prompt}]
}
print(json.dumps(payload))
INNERPY
)

if [[ -z "$PAYLOAD" ]]; then
  echo "BLOQUEADO: no se pudo construir el payload LLM — sin revision no hay resumen valido." >&2
  exit 2
fi

LLM_RESPONSE=$(curl -s --connect-timeout 3 --max-time "$LLM_TIMEOUT" \
  "${PROXY_URL}/v1/messages" \
  -H "Content-Type: application/json" \
  -H "x-api-key: ${ANTHROPIC_API_KEY:-placeholder}" \
  -H "anthropic-version: 2023-06-01" \
  -d "$PAYLOAD" 2>/dev/null)
CURL_RC=$?

if [[ -z "$LLM_RESPONSE" ]]; then
  case "$CURL_RC" in
    28) echo "BLOQUEADO: proxy LLM no respondio en ${LLM_TIMEOUT}s — resumen sin revisar." >&2 ;;
    7)  echo "BLOQUEADO: proxy LLM no accesible (${PROXY_URL}, conexion rechazada) — resumen sin revisar." >&2 ;;
    *)  echo "BLOQUEADO: proxy LLM no respondio (curl ${CURL_RC}) — resumen sin revisar." >&2 ;;
  esac
  echo "  Reintenta cuando el proxy responda." >&2
  exit 2
fi

# Extraer bloque text (puede haber bloque thinking previo en modelos locales)
JSON_BLOCK=$(python3 -c "
import sys, json, re
try:
    d = json.load(sys.stdin)
    for block in d.get('content', []):
        if block.get('type') == 'text':
            text = block['text'].strip()
            m = re.search(r'\{[^{}]+\}', text)
            if m:
                print(m.group(0))
                sys.exit(0)
    sys.exit(1)
except Exception:
    sys.exit(1)
" <<< "$LLM_RESPONSE" 2>/dev/null || true)

if [[ -z "$JSON_BLOCK" ]]; then
  echo "BLOQUEADO: respuesta LLM no parseable — resumen sin revisar." >&2
  exit 2
fi

OK=$(python3 -c "
import sys, json
try:
    d = json.loads(sys.argv[1])
    ok = d.get('ok')
    # Solo booleanos reales: la cadena \"false\" o un 1 no son un veredicto.
    print('true' if ok is True else 'false' if ok is False else 'unknown')
except Exception:
    print('unknown')
" "$JSON_BLOCK" 2>/dev/null || echo "unknown")

REASON=$(python3 -c "
import sys, json
try:
    d = json.loads(sys.argv[1])
    print(d.get('reason', ''))
except Exception:
    print('')
" "$JSON_BLOCK" 2>/dev/null || true)

if [[ "$OK" == "true" ]]; then
  echo "PR summary OK — revision LLM superada." >&2
  exit 0
elif [[ "$OK" == "false" ]]; then
  echo "BLOQUEADO: .pr-summary.md no supera la revision de calidad." >&2
  echo "" >&2
  echo "  Motivo: ${REASON}" >&2
  echo "" >&2
  printf "  Reescribe '## Qu\u00e9 hace este PR (en lenguaje no t\u00e9cnico)'\n" >&2
  echo "  y vuelve a ejecutar gh pr create." >&2
  exit 2
else
  echo "BLOQUEADO: resultado LLM ambiguo (sin «ok» booleano) — resumen sin revisar." >&2
  exit 2
fi
