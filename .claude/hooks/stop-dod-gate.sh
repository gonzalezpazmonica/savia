#!/usr/bin/env bash
set -uo pipefail
# GIT_* heredadas mandan sobre el cwd: el diff que respalda la promesa sería de otro repo.
for _v in $(compgen -e GIT_); do unset "$_v"; done
# stop-dod-gate.sh — SE-336 S2: DoD gate determinista sobre la respuesta final.
#
# Lee el último mensaje de texto del assistant (mismo parser que
# postponement-judge.sh) y aplica reglas DOD deterministas:
#
#   DOD-001  Promesa de mejora sin acción de respaldo en el turno  → BLOCK*
#            ("la próxima vez X", "a partir de ahora X", ...) sin diff/artefacto
#   DOD-002  Afirmación material sin referencia verificable        → WARN
#   DOD-003  Idioma de la respuesta ≠ idioma del perfil activo     → WARN
#   DOD-004  Estado afirmado sin comprobación en el turno (CRIT-034) → BLOCK
#   DOD-005  Decisión preguntada en prosa sin AskUserQuestion (CRIT-038) → BLOCK
#
# *BLOCK solo en modo block (SAVIA_DOD_GATE_MODE=block). Por defecto warn
#  (SE-336 S2: primer sprint WARN-only, promoción condicionada a FP medidos).
#
# Antiloop (RN-02): máximo 1 bloqueo por sesión — stop_hook_active o contador
# hace pasar la segunda invocación. Fail-open operativo: exit 0 siempre.
#
# Wiring: Stop event en .claude/settings.json. PURE_BASH, sin red, sin LLM.
# Master switch: SAVIA_DOD_GATE=off → exit 0 inmediato.

MASTER_SWITCH="${SAVIA_DOD_GATE:-on}"
GATE_MODE="${SAVIA_DOD_GATE_MODE:-warn}"
LOG_DIR="${SAVIA_DOD_GATE_LOG_DIR:-${SAVIA_WORKSPACE_DIR:-$(pwd)}/output/turn-sdlc}"

[[ "$MASTER_SWITCH" == "off" ]] && exit 0

INPUT=$(cat)

# ── Antiloop 1: stop_hook_active (Claude Code marca re-entrada) ─────────────
STOP_ACTIVE=$(echo "$INPUT" | jq -r '.stop_hook_active // false' 2>/dev/null)
[[ "$STOP_ACTIVE" == "true" ]] && exit 0

# ── Antiloop 2: contador por sesión, hard cap 1 bloqueo DOD-001 ─────────────
# Solo limita DOD-001; DOD-004/005 tienen su propio contador por turno y DOD-002/003 se siguen evaluando.
SESSION_ID=$(echo "$INPUT" | jq -r '.session_id // "unknown"' 2>/dev/null)
COUNTER_FILE="${TMPDIR:-/tmp}/stop-dod-gate-${SESSION_ID}.count"
DOD001_SPENT=false
[[ -f "$COUNTER_FILE" ]] && DOD001_SPENT=true

# ── Transcript: último mensaje de texto del assistant ───────────────────────
TRANSCRIPT=$(echo "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)
if [[ -z "$TRANSCRIPT" || ! -f "$TRANSCRIPT" ]]; then
  # Sin transcript no hay evaluación: señal explícita (no un pase silencioso). No bloquea: sin el
  # transcript no se puede probar ninguna infracción y un bloqueo ciego entraría en bucle.
  echo '{"hookSpecificOutput":{"hookEventName":"Stop","additionalContext":"DoD Gate [DOD-000]: transcript no disponible; la respuesta final NO se ha evaluado (DOD-001..005 desconocidos). Revisa a mano la respuesta antes de darla por buena."}}'
  exit 0
fi

LAST_TEXT=$(tac "$TRANSCRIPT" 2>/dev/null | head -50 | while IFS= read -r line; do
  role=$(echo "$line" | jq -r '.type // empty' 2>/dev/null)
  [[ "$role" != "assistant" ]] && continue
  text=$(echo "$line" | jq -r '.message.content[]? | select(.type=="text") | .text' 2>/dev/null)
  if [[ -n "$text" ]]; then
    printf '%s\n' "$text"
    break
  fi
done)
[[ -z "$LAST_TEXT" ]] && exit 0

# ── Normalización: lowercase + acentos a ASCII (patrón postponement-judge) ──
NORMALIZED=$(printf '%s' "$LAST_TEXT" \
  | awk '{print tolower($0)}' \
  | sed 's/á/a/g; s/é/e/g; s/í/i/g; s/ó/o/g; s/ú/u/g; s/ñ/n/g; s/ü/u/g')

mkdir -p "$LOG_DIR" 2>/dev/null || LOG_DIR="${TMPDIR:-/tmp}"
log_event() {
  # Privacidad: hash del texto, nunca el texto completo.
  local rule="$1" severity="$2" detail="$3"
  local qh
  qh=$(printf '%s' "$LAST_TEXT" | sha256sum | cut -c1-16)
  printf '{"ts":"%s","rule":"%s","severity":"%s","detail":"%s","query_hash":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$rule" "$severity" "$detail" "$qh" \
    >> "$LOG_DIR/dod-gate.jsonl" 2>/dev/null || true
}

# ── DOD-001: promesa de mejora sin acción ────────────────────────────────────
PROMISE_PATTERNS=(
  'la proxima vez'
  'a partir de ahora'
  'de ahora en adelante'
  'en adelante (lo|hare|usare|seguire)'
  'en el futuro (lo|hare|usare|seguire|aplicare)'
  'nunca mas voy? a'
  'no volvere? a'
  'next time i( |\x27)?(will|will not|won|\x27ll)'
  'from now on i( |\x27)?(will|\x27ll)'
  'going forward,? i( |\x27)?(will|\x27ll)'
)
PROMISE_HIT=""
for pat in "${PROMISE_PATTERNS[@]}"; do
  if grep -qE "$pat" < <(printf '%s' "$NORMALIZED"); then
    PROMISE_HIT="$pat"
    break
  fi
done

if [[ -n "$PROMISE_HIT" && "$DOD001_SPENT" != "true" ]]; then
  # ¿Hay acción de respaldo ese turno? Detección delimitada al CWD del hook:
  # diff del working tree o ficheros recientes (≤30 min) fuera de dirs de ruido.
  ACTION_TAKEN=false
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    if ! git diff --quiet 2>/dev/null || ! git diff --cached --quiet 2>/dev/null; then
      ACTION_TAKEN=true
    fi
  fi
  if [[ "$ACTION_TAKEN" != "true" ]]; then
    if find . -maxdepth 4 -newermt '-30 minutes' -type f \
         -not -path './.git/*' -not -path './output/*' -not -path './node_modules/*' \
         -not -path './.scm/*' -not -path './vaults/*' -not -name '*.count' \
         -print -quit 2>/dev/null | grep -q .; then
      ACTION_TAKEN=true
    fi
  fi

  if [[ "$ACTION_TAKEN" != "true" ]]; then
    log_event "DOD-001" "block" "promise-pattern without backing action"
    if [[ "$GATE_MODE" == "block" ]]; then
      echo 1 > "$COUNTER_FILE" 2>/dev/null || true
      REASON="DoD Gate [DOD-001]: tu respuesta contiene una promesa de mejora sin acción de respaldo en este turno (patrón: '$PROMISE_HIT'). Una promesa sin acción es una afirmación vacía (LP-20260822-b20596e1). Continúa UNA iteración: convierte la promesa en acción concreta (crea el artefacto, edita el fichero, registra la propuesta) o reformula la respuesta sin la promesa. No repitas la promesa."
      jq -n --arg r "$REASON" '{decision: "block", reason: $r}'
    fi
    exit 0
  fi
fi

# ── DOD-004 / DOD-005 (CRIT-034, CRIT-038): estado sin verificar y decisiones en prosa ──
# Solo se paga el coste de leer el turno si el texto casa con los patrones (grep barato primero).
# Bloquean por defecto (SAVIA_DOD_STATUS_MODE=block); antiloop por turno, no por sesión.
# Excepción explícita a SE-336 S2/RN-02 (warn-first): CRIT-034 y CRIT-038 son linea_roja
# human_authored (operadora, 2026-10-04) tras repetirse el fallo en producción; warn ya se
# demostró insuficiente. Reversible con SAVIA_DOD_STATUS_MODE=warn.
STATUS_MODE="${SAVIA_DOD_STATUS_MODE:-block}"
STATUS_RE='(esta|sigue|queda|va) (en marcha|en curso|corriendo)|ya esta listo|esta listo para|estoy esperando|sigo esperando|te aviso (en cuanto|cuando)|en cuanto termine'
PROSE_Q_RE='[?][[:space:]]*$'
PROSE_Q_WORDS='quieres|prefieres|lo lanzo|espero|sigo con|te parece|lo hago|confirmas|procedo|empiezo|lanzas|hago'
HIT_STATUS=""; HIT_PROSE=""
grep -qE "$STATUS_RE" < <(printf '%s' "$NORMALIZED") && HIT_STATUS=1
grep -qE "$PROSE_Q_RE" < <(printf '%s' "$NORMALIZED" | grep -E "$PROSE_Q_WORDS") && HIT_PROSE=1
if [[ -n "$HIT_STATUS$HIT_PROSE" ]]; then
  # Herramientas usadas en el turno actual (desde el último mensaje de texto del usuario).
  TURN_TOOLS=$(python3 - "$TRANSCRIPT" <<'PYEOF' 2>/dev/null || true
import json, sys
tools = []
for line in reversed(open(sys.argv[1], encoding="utf-8").read().splitlines()):
    try: e = json.loads(line)
    except Exception: continue
    c = (e.get("message") or {}).get("content")
    if e.get("type") == "user":
        if isinstance(c, str) or any(isinstance(b, dict) and b.get("type") == "text" for b in (c or [])):
            break
        continue
    if e.get("type") == "assistant" and isinstance(c, list):
        tools += [b.get("name", "") for b in c if isinstance(b, dict) and b.get("type") == "tool_use"]
print(" ".join(tools))
PYEOF
)
  TURN_KEY=$(printf '%s' "$LAST_TEXT" | sha256sum | cut -c1-16)
  TURN_COUNTER="${TMPDIR:-/tmp}/stop-dod-gate-${SESSION_ID}-${TURN_KEY}.turn"
  REASON=""
  if [[ -n "$HIT_PROSE" && " $TURN_TOOLS " != *" AskUserQuestion "* ]]; then
    log_event "DOD-005" "block" "decision question in prose without AskUserQuestion"
    REASON="DoD Gate [DOD-005] (CRIT-038): planteas una decisión o confirmación como pregunta en prosa. Toda decisión de la operadora va con AskUserQuestion (opciones, consecuencias y recomendación). Sustituye la pregunta en prosa por una pregunta interactiva."
  elif [[ -n "$HIT_STATUS" && -z "${TURN_TOOLS// /}" ]]; then
    log_event "DOD-004" "block" "status claim without verification in turn"
    REASON="DoD Gate [DOD-004] (CRIT-034): afirmas estado («en marcha», «listo», «esperando», «te aviso…») sin ninguna comprobación en este turno. Verifica la fuente ahora (git y ficheros, estado y SHA del PR, checks del SHA exacto, marca de fin del agente) y reformula con lo comprobado, o elimina la afirmación."
  fi
  if [[ -n "$REASON" && "$STATUS_MODE" == "block" && ! -f "$TURN_COUNTER" ]]; then
    echo 1 > "$TURN_COUNTER" 2>/dev/null || true
    jq -n --arg r "$REASON" '{decision: "block", reason: $r}'
    exit 0
  fi
fi

# ── DOD-002: afirmación de resultado con cifras sin referencia verificable ───
# Solo WARN (RN-03). Heurística conservadora: cifras de resultado + ausencia
# de file:line, rutas de test/scripts/docs o comando bash en el propio texto.
if grep -qE '[0-9]+ */ *[0-9]+ *(tests?|verde|green|pass)|[0-9]+ (de|/) [0-9]+ (passing|pasando|pasan)' < <(printf '%s' "$NORMALIZED"); then
  if ! grep -qE ':[0-9]+|tests/[a-zA-Z0-9._-]+|scripts/[a-zA-Z0-9._-]+|docs/[a-zA-Z0-9._/-]+|\.bats|\.sh|bash |output/[a-zA-Z0-9._/-]+' < <(printf '%s' "$LAST_TEXT"); then
    log_event "DOD-002" "warn" "result-claim without verifiable reference"
    echo '{"hookSpecificOutput":{"hookEventName":"Stop","additionalContext":"DoD Gate [DOD-002]: has afirmado resultados con cifras sin referencia verificable (file:line, ruta de test, comando). Cita la fuente de cada cifra antes de entregar."}}'
    exit 0
  fi
fi

# ── DOD-003: idioma de la respuesta ≠ idioma del perfil ──────────────────────
WS_ROOT="${SAVIA_WORKSPACE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
PROFILE_LANG="es"
ACTIVE_USER="$WS_ROOT/.claude/profiles/active-user.md"
if [[ -f "$ACTIVE_USER" ]]; then
  SLUG=$(awk '/^active_slug:/{gsub(/[",]/,""); sub(/^[^:]*:[[:space:]]*/,""); print; exit}' "$ACTIVE_USER" 2>/dev/null)
  PREF="$WS_ROOT/.claude/profiles/users/$SLUG/preferences.md"
  [[ -f "$PREF" ]] && \
    PROFILE_LANG=$(awk '/^language:/{gsub(/[",]/,""); sub(/^[^:]*:[[:space:]]*/,""); print; exit}' "$PREF" 2>/dev/null)
fi
PROFILE_LANG="${PROFILE_LANG:-es}"

# Heurística de detección de idioma (stopwords):
detect_lang() {
  local t="$1"
  local es en
  es=$(printf '%s' "$t" | grep -oiE '\b(que|de|la|el|los|las|una|para|con|pero|porque|este|esta|como|muy|mas|sin|sobre|tambien|ya|hoy|hemos|estoy|estamos|he|has)\b' 2>/dev/null | wc -l)
  en=$(printf '%s' "$t" | grep -oiE '\b(the|and|of|to|in|is|it|that|for|with|this|but|not|are|was|we|you|i)\b' 2>/dev/null | wc -l)
  if (( en > es * 2 && en > 3 )); then printf 'en'; else printf 'es'; fi
}
if [[ "$PROFILE_LANG" == "es" ]]; then
  DETECTED=$(detect_lang "$LAST_TEXT")
  if [[ "$DETECTED" == "en" ]]; then
    log_event "DOD-003" "warn" "response language (en) != profile language (es)"
    echo '{"hookSpecificOutput":{"hookEventName":"Stop","additionalContext":"DoD Gate [DOD-003]: la respuesta detectada está en inglés pero el idioma del perfil activo es español. Responde en el idioma del perfil."}}'
    exit 0
  fi
fi

exit 0
