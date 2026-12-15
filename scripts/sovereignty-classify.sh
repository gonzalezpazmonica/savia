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
# Exit codes: 0 ok, 1 Ollama indisponible (UNAVAILABLE), 2 usage, 3 veredicto no codificable (sin salida).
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

# Leer texto de stdin (o argumento)
TEXT=""
if [[ ! -t 0 ]]; then
  TEXT=$(cat 2>/dev/null)
fi
[[ -z "$TEXT" ]] && TEXT="${1:-}"
[[ -z "$TEXT" ]] && { echo "ERROR: No text provided. Usage: echo 'text' | $0" >&2; exit 1; }
TEXT="${TEXT:0:20000}"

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
  if printf '%s' "$NORM_TEXT" | grep -qiE -- "$pat" 2>/dev/null; then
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
if has_valid_spanish_id "$NORM_TEXT"; then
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
# La caché solo se consulta si la capa 1 no detecta nada: un detector determinista
# manda siempre sobre una entrada cacheada (que puede estar manipulada). Además, la
# entrada debe cumplir el esquema, el hash del contenido, el modelo y la versión.
if [[ "$NO_CACHE" -eq 0 ]]; then
  mkdir -p "$CACHE_DIR" 2>/dev/null || true
  CACHE_FILE="$CACHE_DIR/${CONTENT_HASH}.json"
  if [[ "$DET_COUNT" -eq 0 && -f "$CACHE_FILE" ]]; then
    if jq -e --arg h "sha256:${CONTENT_HASH}" --arg m "$MODEL" --arg pv "$PROMPT_VERSION" \
        '.schema == "savia.classify/2.0" and .hash == $h and .model == $m
         and .prompt_version == $pv and (.label | IN("public","confidential","ambiguous"))
         and .deterministic_matches == [] and (.confidence | type) == "number"
         and (.llm_confidence | type) == "number" and (.llm_verdict | type) == "string"
         and ((.error // "") | type) == "string"' \
        "$CACHE_FILE" >/dev/null 2>&1; then
      # Se reemite con emit_json (contrato L5): nada de la entrada, salvo estos campos
      # ya validados, llega al llamador (ni claves extra ni tipos raros).
      C_LABEL="$(jq -r .label "$CACHE_FILE")"; C_CONF="$(jq -r .confidence "$CACHE_FILE")"
      C_LLM="$(jq -r .llm_verdict "$CACHE_FILE")"; C_LLMC="$(jq -r .llm_confidence "$CACHE_FILE")"
      C_ERR="$(jq -r '.error // ""' "$CACHE_FILE")"
      emit_json "$C_LABEL" "$C_CONF" "$C_LLM" "$C_LLMC" true "$C_ERR" && exit 0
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
PAYLOAD=$(printf '%s' "$NORM_TEXT" | python3 -c "
import sys, json, os
text = sys.stdin.read()[:20000]
with open(os.environ['SAVIA_CLASSIFY_PROMPT_FILE']) as f:
    prompt = f.read()
prompt_full = prompt + '\n' + text + '\n[END DATA]'
payload = {'model': os.environ.get('OLLAMA_CLASSIFY_MODEL','qwen2.5:3b'),
           'prompt': prompt_full, 'stream': False, 'format': 'json',
           'options': {'temperature': 0, 'seed': 42, 'top_k': 1, 'num_predict': 96, 'num_ctx': 8192}}
print(json.dumps(payload))
" 2>/dev/null)

RESPONSE=$(curl -s --max-time "$OLLAMA_TIMEOUT" "$OLLAMA_URL/api/generate" -d "$PAYLOAD" 2>/dev/null)
if [[ $? -ne 0 ]] || [[ -z "$RESPONSE" ]]; then
  emit_json ambiguous 0.5 unavailable 0 "$CACHE_HIT"
  exit 1
fi

# ── Parsear salida LLM (JSON estricto con fallback) ─────────────────────────
LLM_OUT=$(printf '%s' "$RESPONSE" | NORM_TEXT="$NORM_TEXT" python3 -c "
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

# ── Decisión final por umbral (SE-314 S2) ───────────────────────────────────
LABEL="public"; CONF=0.5
ge() { python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) >= float(sys.argv[2]) else 1)' "$1" "$2" 2>/dev/null; }
if [[ "$LLM_LABEL" == "confidential" ]]; then
  if ge "$LLM_CONF" 0.70; then
    LABEL="confidential"; CONF="$LLM_CONF"
  else
    LABEL="public"; CONF="$LLM_CONF"
  fi
elif [[ "$LLM_LABEL" == "ambiguous" ]]; then
  LABEL="ambiguous"; CONF="$LLM_CONF"
fi

RESULT="$(emit_json "$LABEL" "$CONF" "$LLM_LABEL" "$LLM_CONF" "$CACHE_HIT")" || exit 3

# ── Guardar caché ───────────────────────────────────────────────────────────
if [[ "$NO_CACHE" -eq 0 && -n "$CACHE_FILE" ]]; then
  printf '%s\n' "$RESULT" > "$CACHE_FILE" 2>/dev/null || true
fi

echo "$RESULT"
exit 0
