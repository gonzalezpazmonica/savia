#!/usr/bin/env bash
# sovereignty-classify.sh — SE-314: clasificador determinista de soberanía de datos.
#
# Reemplaza a ollama-classify.sh como API pública (que queda como shim deprecado).
# Diseño (SE-314 §4):
#   - Capa 1 determinista: regex de credenciales/IPs/base64 → BLOCK sin LLM
#   - Capa 2: LLM local (Ollama) SOLO para contexto de negocio/personas, con
#     seed fijo + top_k=1 + format=json (determinismo); num_ctx=8192 para que
#     un texto de 20k caracteres no trunque las instrucciones (el default 4096 lo hacía)
#   - Salida JSON estricta (schema savia.classify/2.0) con confidence + hash
#   - Caché por hash de contenido (output/classifier-cache/{sha256}.json)
#
# Uso:
#   echo 'text' | sovereignty-classify.sh [--context-path <path>] [--model <id>] [--no-cache]
#
# Salida (JSON):
#   {schema, hash, label, confidence, deterministic_matches[],
#    llm_verdict, llm_confidence, cache_hit, model, seed, prompt_version}
#
# Exit codes: 0 ok (label ambiguous = dudoso), 1 sin texto, 2 usage, 3 sin veredicto (no se pudo leer
# entero o codificar, o OLLAMA_TIMEOUT fuera de 1-600; sin salida), 4 no terminó a tiempo: SOVEREIGNTY_DEADLINE o el máximo de una
# llamada al modelo (sin salida).
set -uo pipefail

CONTEXT_PATH=""
MODEL="${OLLAMA_CLASSIFY_MODEL:-qwen2.5:3b}"
NO_CACHE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --context-path) CONTEXT_PATH="$2"; shift 2 ;;
    --model)        MODEL="$2"; shift 2 ;;
    --no-cache)     NO_CACHE=1; shift ;;
    *) echo "usage: sovereignty-classify.sh [--context-path <p>] [--model <id>] [--no-cache]" >&2; exit 2 ;;
  esac
done

REPO_ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
PROMPT_FILE="$REPO_ROOT/config/classifier/prompt-v3.txt"
CACHE_DIR="$REPO_ROOT/output/classifier-cache"
PROMPT_VERSION="classify-prompt-v3+$(sha256sum "$PROMPT_FILE" 2>/dev/null | cut -c1-8)"  # hash: editing the prompt invalidates the cache
# Hash of this script (layer-1 detectors included): changing a deterministic rule
# must not reuse verdicts cached under the old rule.
PROMPT_VERSION="${PROMPT_VERSION}+l1-$(sha256sum "${BASH_SOURCE[0]}" 2>/dev/null | cut -c1-8)"
SEED=42
OLLAMA_URL="${OLLAMA_URL:-http://127.0.0.1:11434}"
OLLAMA_TIMEOUT="${OLLAMA_TIMEOUT:-15}"
# Llega a (( )), que ejecuta órdenes escritas dentro del valor: solo un entero positivo.
[[ "$OLLAMA_TIMEOUT" =~ ^[1-9][0-9]{0,5}$ ]] || OLLAMA_TIMEOUT=15

# Leer texto de stdin (o argumento)
TEXT=""
if [[ ! -t 0 ]]; then
  TEXT=$(cat 2>/dev/null)
fi
[[ -z "$TEXT" ]] && TEXT="${1:-}"
[[ -z "$TEXT" ]] && { echo "ERROR: No text provided. Usage: echo 'text' | $0" >&2; exit 1; }
# El texto se revisa ENTERO. El modelo lo lee por tramos (CHUNK, con solape para no partir un dato);
# si un tramo llena NUM_CTX el modelo no lo leyó entero y se parte en dos (hasta MIN_SPLIT).
# SOVEREIGNTY_DEADLINE (segundos, lo fija el gate) es el plazo total: si no caben todos, exit 4 sin veredicto.
CHUNK=20000
OVERLAP=500
NUM_CTX=8192
NUM_PREDICT=96
MIN_SPLIT=2000
DEADLINE="${SOVEREIGNTY_DEADLINE:-0}"
[[ "$DEADLINE" =~ ^[0-9]+$ ]] || DEADLINE=0

# ── Hash de contenido (normalizado) ─────────────────────────────────────────
NORM_TEXT="$(printf '%s' "$TEXT" | python3 -c "import sys,unicodedata;print(unicodedata.normalize('NFKC',sys.stdin.read()))" 2>/dev/null || printf '%s' "$TEXT")"
CONTENT_HASH="$(printf '%s' "$NORM_TEXT" | sha256sum | cut -d' ' -f1)"

# ── Capa 1: detección determinista (siempre bloquea en N1, sin LLM) ─────────
DETECTED=()
DET_COUNT=0
detect() {
  local kind="$1"; shift
  local pat="$1"
  # Soporte para '--' como separador (patrones que empiezan por guion)
  [[ "$pat" == "--" ]] && pat="$2"
  # grep -c capturado: lee toda la entrada. Con -q (o con la salida a /dev/null) salía
  # al primer acierto, printf recibía SIGPIPE (más de 64 KiB) y pipefail perdía el acierto.
  local n
  if n=$(printf '%s' "$NORM_TEXT" | grep -ciE -- "$pat" 2>/dev/null); then
    DETECTED+=("$kind")
    DET_COUNT=$((DET_COUNT + 1))
  fi
}
detect "aws_key"          "AKIA[0-9A-Z]{16}"
detect "github_token"     "(ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{82,})"
detect "openai_key"       'sk-(proj-)?[A-Za-z0-9]{32,}'
detect "connection_string" '(jdbc:|mongodb[+]srv://|Server=.*[Pp]assword=)'
detect "azure_sas"        'sv=20[0-9]{2}-'
detect "private_key"      -- '-----BEGIN.*PRIV[AEIOU]*TE KEY-----'
detect "internal_ip"      '(192\.168\.[0-9]+\.[0-9]+|10\.[0-9]+\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+)'

# DNI/NIF y NIE: solo cuentan si la letra de control es válida
# (TRWAGMYFPDXBNJZSQVHLCKE[número % 23]; en el NIE, X=0, Y=1, Z=2). Sin esta
# comprobación, cualquier literal con 8 dígitos + letra (p. ej. el alfabeto
# "23456789ABCDEFGHJKMNPQRSTVWXYZ") se bloqueaba como confidencial.
has_valid_spanish_id() {
  # LC_ALL=C: en locales UTF-8, [0-9] de =~ casa dígitos no ASCII (١, ۱, ०…) y
  # la aritmética posterior abortaba la detección entera (fail-open).
  local LC_ALL=C
  local rest="$1" core num letter
  local letters="TRWAGMYFPDXBNJZSQVHLCKE"
  local re='(^|[^0-9A-Za-z])([XYZxyz])([0-9]{7})([A-Za-z])([^0-9]|$)|(^|[^0-9])([0-9]{8})([A-Za-z])([^0-9]|$)'
  while [[ "$rest" =~ $re ]]; do
    if [[ -n "${BASH_REMATCH[2]}" ]]; then
      core="${BASH_REMATCH[2]}${BASH_REMATCH[3]}${BASH_REMATCH[4]}"
      case "${BASH_REMATCH[2]}" in [Xx]) num=0 ;; [Yy]) num=1 ;; *) num=2 ;; esac
      num="$num${BASH_REMATCH[3]}"; letter="${BASH_REMATCH[4]}"
    else
      core="${BASH_REMATCH[7]}${BASH_REMATCH[8]}"
      num="${BASH_REMATCH[7]}"; letter="${BASH_REMATCH[8]}"
    fi
    # Guarda: solo dígitos ASCII llegan a $((…)); un candidato raro se salta,
    # nunca aborta la revisión del resto del texto.
    if [[ "$num" =~ ^[0-9]+$ && "${letters:$((10#$num % 23)):1}" == "${letter^^}" ]]; then
      return 0
    fi
    rest="${rest#*"$core"}"   # avanza: los bordes no se consumen entre candidatos
  done
  return 1
}
# La misma regla en python: el bucle de bash es cuadrático y con cientos de KB no terminaba.
# rc 0 = hay documento, 1 = no hay; cualquier otro = no se pudo revisar.
spanish_id() {
  command -v python3 >/dev/null 2>&1 || { has_valid_spanish_id "$1"; return; }
  printf '%s' "$1" | python3 -c '
import re, sys
text = sys.stdin.buffer.read().decode("utf-8", "replace")
L = "TRWAGMYFPDXBNJZSQVHLCKE"
rx = re.compile(r"([XYZxyz])([0-9]{7})([A-Za-z])(?![0-9])|([0-9]{8})([A-Za-z])(?![0-9])")
pos = end = 0  # end: final del candidato anterior, que vale como borde izquierdo (documentos pegados)
while True:
    m = rx.search(text, pos)
    if not m:
        break
    i = m.start()
    glued = "0123456789" + ("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ" if m.group(1) else "")
    if i != end and i > 0 and text[i - 1] in glued:
        pos = i + 1
        continue
    if m.group(1):
        num, letter = {"x": "0", "y": "1"}.get(m.group(1).lower(), "2") + m.group(2), m.group(3)
    else:
        num, letter = m.group(4), m.group(5)
    if L[int(num) % 23] == letter.upper():
        sys.exit(0)
    pos = end = m.end()
sys.exit(1)
'
}
ID_RC=0
spanish_id "$NORM_TEXT" || ID_RC=$?
(( ID_RC > 1 )) && { echo "ERROR: no se pudo revisar el texto entero" >&2; exit 3; }
if [[ "$ID_RC" -eq 0 ]]; then
  DETECTED+=("dni_nif")
  DET_COUNT=$((DET_COUNT + 1))
fi

# Lista JSON con jq: cada detección es un elemento (antes `printf '%s'` las
# pegaba en una sola cadena, p. ej. "aws_keyinternal_ip").
DET_JSON="$(jq -cn '$ARGS.positional' --args ${DETECTED[@]+"${DETECTED[@]}"})"

# ── Veredicto JSON (clase L5) ───────────────────────────────────────────────
# Todos los valores pasan por jq --arg/--argjson: un modelo (--model) o una
# ruta con comillas no puede añadir claves ni cambiar label. Los números y
# booleanos se validan antes de --argjson; si no lo son, no se emite nada
# (rc 3) y el gate trata la salida vacía como fallo, nunca como public.
# emit_json <label> <confidence> <llm_verdict> <llm_confidence> <cache_hit> [error]
emit_json() {
  local num='^-?[0-9]+([.][0-9]+)?([eE][-+]?[0-9]+)?$'
  [[ "$2" =~ $num && "$4" =~ $num && "$SEED" =~ ^[0-9]+$ ]] || { echo "ERROR: número no válido en el veredicto" >&2; return 3; }
  [[ "$5" == "true" || "$5" == "false" ]] || { echo "ERROR: cache_hit no booleano" >&2; return 3; }
  jq -cn --arg hash "sha256:${CONTENT_HASH}" --arg label "$1" --argjson conf "$2" \
    --argjson dets "$DET_JSON" --arg llm "$3" --argjson llm_conf "$4" \
    --argjson cache_hit "$5" --arg model "$MODEL" --argjson seed "$SEED" \
    --arg pv "$PROMPT_VERSION" --arg err "${6:-}" \
    '{schema:"savia.classify/2.0", hash:$hash, label:$label, confidence:$conf,
      deterministic_matches:$dets, llm_verdict:$llm, llm_confidence:$llm_conf,
      cache_hit:$cache_hit, model:$model, seed:$seed, prompt_version:$pv}
     + (if $err == "" then {} else {error:$err} end)'
}

# ── Caché (SE-314 S4) ──────────────────────────────────────────────────────
CACHE_HIT=false
CACHE_FILE=""
if [[ "$NO_CACHE" -eq 0 ]]; then
  mkdir -p "$CACHE_DIR" 2>/dev/null || true
  CACHE_FILE="$CACHE_DIR/${CONTENT_HASH}.json"
  if [[ -f "$CACHE_FILE" ]]; then
    # Invalida si cambia modelo o prompt_version
    C_MODEL="$(jq -r '.model // empty' "$CACHE_FILE" 2>/dev/null)"
    C_PROMPT="$(jq -r '.prompt_version // empty' "$CACHE_FILE" 2>/dev/null)"
    if [[ "$C_MODEL" == "$MODEL" && "$C_PROMPT" == "$PROMPT_VERSION" ]]; then
      jq -c '. + {cache_hit:true}' "$CACHE_FILE" 2>/dev/null
      exit 0
    fi
  fi
fi

# ── Capa 1 concluyente: secreto real → BLOCK sin LLM ────────────────────────
if [[ "$DET_COUNT" -gt 0 ]]; then
  emit_json confidential 0.99 "" 0 "$CACHE_HIT"
  exit $?
fi

# ── Capa 2: LLM local (solo contexto, sin match determinista) ──────────────
# Contenido muy corto o sin contexto de negocio → public sin LLM
if [[ ${#TEXT} -lt 50 ]]; then
  emit_json public 0.65 public 0.65 "$CACHE_HIT"
  exit $?
fi

# El plazo de cada llamada al modelo entra en aritmética de bash: entero de 1 a 600 segundos o no hay
# veredicto (los controles bloquean). Lo decidido arriba sin modelo no depende de él.
[[ "$OLLAMA_TIMEOUT" =~ ^[1-9][0-9]{0,2}$ ]] && (( OLLAMA_TIMEOUT <= 600 )) ||
  { echo "ERROR: OLLAMA_TIMEOUT no válido (entero de 1 a 600 segundos); sin veredicto" >&2; exit 3; }

# Verificar Ollama
if ! curl -s --max-time 5 "$OLLAMA_URL/api/tags" >/dev/null 2>&1; then
  # SE-314 S4/AC-S4.1: ante LLM indisponible, la decisión es determinista
  # (sin secretos detectados) y DEBE cachearse para que la 2ª clasificación
  # del mismo contenido sea cache_hit sin depender de Ollama. El gate decide
  # ambiguous → WARN en N1 (nunca BLOCK). exit 0 (veredicto disponible).
  RESULT="$(emit_json ambiguous 0.5 unavailable 0 "$CACHE_HIT" ollama_unavailable)" || exit 3
  if [[ "$NO_CACHE" -eq 0 && -n "$CACHE_FILE" ]]; then
    printf '%s\n' "$RESULT" > "$CACHE_FILE" 2>/dev/null || true
  fi
  echo "$RESULT"
  exit 0
fi

# Without the versioned prompt the model would run on a one-line fallback that
# drops every rule (placeholders, policy docs, evidence). Fail to ambiguous.
if [[ ! -f "$PROMPT_FILE" ]]; then
  emit_json ambiguous 0.5 unavailable 0 false prompt_missing
  exit $?
fi

export SAVIA_CLASSIFY_PROMPT_FILE="$PROMPT_FILE"
export OLLAMA_CLASSIFY_MODEL="$MODEL"
out_of_time() {
  echo "ERROR: el texto no se leyó entero a tiempo (llamada de ${CURL_MAX:-0}s, plazo total ${DEADLINE}s; tramo $((CHUNK_I + 1)) de ${#SEGMENTS[@]}); sin veredicto" >&2
  exit 4
}
# Tramos «inicio fin» (en caracteres) que quedan por leer; los que no caben en el modelo se añaden partidos.
SEGMENT_LIST=$(printf '%s' "$NORM_TEXT" | python3 -c "
import sys
chunk, overlap = int(sys.argv[1]), int(sys.argv[2])
n, start = len(sys.stdin.read()), 0
while True:
    print(start, min(start + chunk, n))
    if start + chunk >= n:
        break
    start += chunk - overlap
" "$CHUNK" "$OVERLAP" 2>/dev/null) || { echo "ERROR: no se pudo trocear el texto" >&2; exit 3; }
mapfile -t SEGMENTS <<<"$SEGMENT_LIST"
[[ "${SEGMENTS[0]}" =~ ^[0-9]+\ [0-9]+$ ]] || { echo "ERROR: no se pudo trocear el texto" >&2; exit 3; }

ge() { python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) >= float(sys.argv[2]) else 1)' "$1" "$2" 2>/dev/null; }
# Acumulado: confidential (>=0.70) corta; si no, ambiguous gana a public; entre public, la confianza menor.
LABEL=""; CONF=0.5; FINAL_LLM_LABEL=""; FINAL_LLM_CONF=0.5; UNPROVEN=0
for (( CHUNK_I = 0; CHUNK_I < ${#SEGMENTS[@]}; CHUNK_I++ )); do
read -r SEG_START SEG_END <<<"${SEGMENTS[CHUNK_I]}"
CURL_MAX="$OLLAMA_TIMEOUT"
if (( DEADLINE > 0 )); then
  LEFT=$(( DEADLINE - SECONDS ))
  (( LEFT < 1 )) && out_of_time
  (( LEFT < CURL_MAX )) && CURL_MAX="$LEFT"
fi
CHUNK_TEXT=$(printf '%s' "$NORM_TEXT" | python3 -c "
import sys
sys.stdout.write(sys.stdin.read()[int(sys.argv[1]):int(sys.argv[2])])
" "$SEG_START" "$SEG_END" 2>/dev/null) || { echo "ERROR: no se pudo trocear el texto" >&2; exit 3; }
PAYLOAD=$(printf '%s' "$CHUNK_TEXT" | python3 -c "
import sys, json, os
text = sys.stdin.read()
with open(os.environ['SAVIA_CLASSIFY_PROMPT_FILE']) as f:
    prompt = f.read()
prompt_full = prompt + '\n' + text + '\n[END DATA]'
payload = {'model': os.environ.get('OLLAMA_CLASSIFY_MODEL','qwen2.5:3b'),
           'prompt': prompt_full, 'stream': False, 'format': 'json',
           'options': {'temperature': 0, 'seed': 42, 'top_k': 1, 'num_predict': int(sys.argv[1]), 'num_ctx': int(sys.argv[2])}}
print(json.dumps(payload, ensure_ascii=False))
" "$NUM_PREDICT" "$NUM_CTX" 2>/dev/null)

# Un tramo sin respuesta es «no terminé», no «dudoso»: sin veredicto, y los controles bloquean.
CURL_RC=0
RESPONSE=$(curl -s --max-time "$CURL_MAX" "$OLLAMA_URL/api/generate" -d "$PAYLOAD" 2>/dev/null) || CURL_RC=$?
(( CURL_RC == 28 )) && out_of_time   # 28: agotó --max-time
if (( CURL_RC != 0 )) || [[ -z "$RESPONSE" ]]; then
  echo "ERROR: el modelo local no respondió a un tramo (curl ${CURL_RC}); sin veredicto" >&2
  exit 3
fi
# curl va sin -f: un error del modelo llega como cuerpo sin el campo «response» y tampoco es un veredicto.
if ! printf '%s' "$RESPONSE" | jq -e 'type == "object" and (.response | type == "string")' >/dev/null 2>&1; then
  echo "ERROR: el modelo local contestó con un error a un tramo; sin veredicto" >&2
  exit 3
fi

# ── ¿Leyó el tramo entero? Al truncar, Ollama devuelve num_ctx tokens leídos ─
# Sin un contador entero mayor que cero no hay prueba de lectura: ese tramo solo puede sumar confidential.
READ_TOKENS=$(printf '%s' "$RESPONSE" | jq -r '.prompt_eval_count | numbers' 2>/dev/null)
[[ "$READ_TOKENS" =~ ^[1-9][0-9]{0,8}$ ]] || { READ_TOKENS=0; UNPROVEN=1; }
if (( READ_TOKENS > NUM_CTX - NUM_PREDICT )); then
  SEG_LEN=$(( SEG_END - SEG_START ))
  if (( SEG_LEN < MIN_SPLIT )); then
    echo "ERROR: el modelo local no puede leer entero un tramo de ${SEG_LEN} caracteres; sin veredicto" >&2
    exit 3
  fi
  SEG_MID=$(( SEG_START + SEG_LEN / 2 ))
  SEGMENTS+=("$SEG_START $(( SEG_MID + OVERLAP / 2 ))" "$(( SEG_MID - OVERLAP / 2 )) $SEG_END")
  continue
fi

# ── Parsear salida LLM (JSON estricto con fallback) ─────────────────────────
LLM_OUT=$(printf '%s' "$RESPONSE" | NORM_TEXT="$CHUNK_TEXT" python3 -c "
import sys, json, os, re
def norm(t):
    return re.sub(r'\s+', ' ', t).strip().lower()
try:
    data = json.load(sys.stdin)
    resp = data.get('response', '')
    try:
        obj = json.loads(resp)
    except Exception:
        # num_predict can cut the JSON inside a long evidence string: recover
        # label/confidence from the prefix; truncated evidence never verifies.
        obj = {}
        m = re.search(r'label\"\s*:\s*\"(\w+)', resp)
        if m:
            obj['label'] = m.group(1)
        m = re.search(r'confidence\"\s*:\s*([0-9.]+)', resp)
        if m:
            obj['confidence'] = m.group(1)
    label = str(obj.get('label', 'ambiguous')).lower()
    confidence = float(obj.get('confidence', 0.5))
    evidence = str(obj.get('evidence', '') or '')
    if label not in ('public','confidential','ambiguous'):
        label = 'ambiguous'
    # Confidential must quote the private datum verbatim. A claim whose
    # evidence is empty or absent from the text is not proof: downgrade to
    # ambiguous (WARN in N1, never BLOCK).
    ev = norm(evidence).strip('\"\'\x60 ')
    # Not private data: documented placeholders (critical-rules-extended Rule 20,
    # confidentiality-auditor) and code identifiers (kebab/snake-case ids such
    # as agent or script names).
    placeholder = ev in ('alice', 'bob', 'carol', 'test-org', 'proyecto-alpha', 'acme-corp',
                         'test company repo', 'example.com', 'example.org')
    identifier = re.fullmatch(r'[a-z0-9]+([-_][a-z0-9]+)+', ev) is not None
    verified = (bool(ev) and ev in norm(os.environ.get('NORM_TEXT', ''))
                and not placeholder and not identifier)
    if label == 'confidential' and not verified:
        label, confidence = 'ambiguous', min(confidence, 0.6)
    print(json.dumps({'label': label, 'confidence': confidence, 'evidence_verified': verified}))
except Exception:
    print(json.dumps({'label': 'ambiguous', 'confidence': 0.5, 'evidence_verified': False}))
" 2>/dev/null)

LLM_LABEL=$(printf '%s' "$LLM_OUT" | jq -r '.label // "ambiguous"' 2>/dev/null)
LLM_CONF=$(printf '%s' "$LLM_OUT" | jq -r '.confidence // 0.5' 2>/dev/null)
# Confianza no numérica (NaN, inf, vacío): el LLM no da veredicto útil →
# ambiguous (WARN), nunca public. Así el número ya está validado para --argjson.
if ! [[ "$LLM_CONF" =~ ^-?[0-9]+([.][0-9]+)?([eE][-+]?[0-9]+)?$ ]]; then
  LLM_LABEL="ambiguous"; LLM_CONF=0.5
fi

# ── Decisión por umbral (SE-314 S2), acumulada entre tramos ─────────────────
if [[ "$LLM_LABEL" == "confidential" ]] && ge "$LLM_CONF" 0.70; then
  LABEL="confidential"; CONF="$LLM_CONF"; FINAL_LLM_LABEL="$LLM_LABEL"; FINAL_LLM_CONF="$LLM_CONF"
  break
elif [[ "$LLM_LABEL" == "ambiguous" ]]; then
  if [[ "$LABEL" != "ambiguous" ]]; then
    LABEL="ambiguous"; CONF="$LLM_CONF"; FINAL_LLM_LABEL="$LLM_LABEL"; FINAL_LLM_CONF="$LLM_CONF"
  fi
elif [[ -z "$LABEL" ]] || { [[ "$LABEL" == "public" ]] && ! ge "$LLM_CONF" "$CONF"; }; then
  LABEL="public"; CONF="$LLM_CONF"; FINAL_LLM_LABEL="$LLM_LABEL"; FINAL_LLM_CONF="$LLM_CONF"
fi
done
# Se decide al final para que un confidential de cualquier tramo conserve su fuerza.
if (( UNPROVEN )) && [[ "$LABEL" != "confidential" ]]; then
  echo "ERROR: el modelo local no dijo cuánto leyó de un tramo; sin veredicto" >&2
  exit 3
fi
LLM_LABEL="$FINAL_LLM_LABEL"; LLM_CONF="$FINAL_LLM_CONF"

RESULT="$(emit_json "$LABEL" "$CONF" "$LLM_LABEL" "$LLM_CONF" "$CACHE_HIT")" || exit 3

# ── Guardar caché ───────────────────────────────────────────────────────────
if [[ "$NO_CACHE" -eq 0 && -n "$CACHE_FILE" ]]; then
  printf '%s\n' "$RESULT" > "$CACHE_FILE" 2>/dev/null || true
fi

echo "$RESULT"
exit 0
