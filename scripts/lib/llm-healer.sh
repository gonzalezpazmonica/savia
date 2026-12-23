#!/usr/bin/env bash
set -uo pipefail
# llm-healer.sh — SE-076 Slice 3
#
# Reusable wrapper: run a query, if it fails with a parseable error,
# feed the error back to an LLM with a corrector prompt and retry. Bounded
# by LLM_HEALER_MAX_ATTEMPTS (default 3). Records recovery rate metrics.
#
# Heredado el patrón del LLM-healing approach de QueryWeaver (FalkorDB) sin
# importar código (AGPL-3.0 incompatible). Re-implementación clean-room.
#
# Usage (programmatic — sourced by other scripts):
#   source scripts/lib/llm-healer.sh
#   heal_run "<query>" "<runner_cmd>" "<heal_prompt_template>"
#
# Usage (CLI):
#   bash scripts/lib/llm-healer.sh --query "<text>" \
#                                  --runner "<command-that-takes-stdin>" \
#                                  --prompt-template "<template-with-{error}>"
#
# Env:
#   LLM_HEALER_MAX_ATTEMPTS  default 3 (1 initial + 2 heal retries)
#   LLM_HEALER_LLM_CMD       default "claude -p" (or set to opencode CLI)
#   LLM_HEALER_STATS_FILE    default ${ROOT}/output/llm-healer-stats.jsonl
#   LLM_HEALER_DEBUG         set to 1 for verbose stderr trace
#   LLM_HEALER_DATA_LEVEL    nivel N1..N4b de la consulta. N3/N4/N4b: el heal solo
#                            va a un proveedor local (ollama, llama-cli...); si no,
#                            falla cerrado sin enviar nada. Solo N1/N2 (sin distinguir
#                            mayusculas ni espacios) pasan; cualquier otro valor definido
#                            se trata como N3+. Sin definir: sin control.
#                            DECISION DE LA OPERADORA (aud13 r1 P1-2): que sin
#                            LLM_HEALER_DATA_LEVEL el valor por defecto falle cerrado
#                            (solo local) cambia el comportamiento de los llamadores; ver
#                            el bloque `case "$(_data_level)"` de heal_run. No se hace aqui.
#
# Exit codes:
#   0 ok (initial success or recovered after healing)
#   1 unhealable — exhausted attempts, last error in stderr
#   2 usage error
#
# Reference: SE-076 (docs/propuestas/SE-076-queryweaver-patterns.md)
# Reference: FalkorDB/QueryWeaver pattern (AGPL — re-implementation only)

ROOT="${PROJECT_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
LLM_HEALER_MAX_ATTEMPTS="${LLM_HEALER_MAX_ATTEMPTS:-3}"
LLM_HEALER_LLM_CMD="${LLM_HEALER_LLM_CMD:-claude -p}"
LLM_HEALER_STATS_FILE="${LLM_HEALER_STATS_FILE:-${ROOT}/output/llm-healer-stats.jsonl}"
LLM_HEALER_DEBUG="${LLM_HEALER_DEBUG:-0}"

_dbg() { [[ "$LLM_HEALER_DEBUG" == "1" ]] && echo "llm-healer: $*" >&2 || true; }


# Lista de PERMITIDOS (aud13 r2 P1-1). Devuelve 0 si el runner NO es seguro:
# la palabra de orden de cada segmento debe estar en la lista literal de
# ejecutores que tratan stdin como datos; todo lo demas (interpretes, envoltorios
# como env/nice/busybox, ${IFS}, $var, comillas partidas, redirecciones a ficheros)
# se rechaza. `bash|sh -c X` solo se admite revisando X como orden; sin -c lee
# stdin como codigo y se rechaza. `timeout [opc] N` se salta y se revisa la orden.
# Nombre historico: _runner_executes_stdin (cierra en fallo: duda = rechazo).
_runner_executes_stdin() {
  # Sin python3 no hay filtro: cerrar (rechazar) en vez de abrir.
  command -v python3 >/dev/null 2>&1 || return 0
  python3 -I -c '
import re, sys
ALLOW = {"cat","grep","egrep","fgrep","head","tail","sort","uniq","wc","tr","cut","jq",
         "read","echo","printf","true","false","test","[","[[","exit","return",":","sleep","date"}
SKIP = {"fi","done","esac","then","else","do","in","!","time","if","elif","while","until"}
WHOLE = {"for","case","select"}
ARITH = {"-eq","-ne","-lt","-le","-gt","-ge"}
VARTEST = {"-v","-R"}
DENYVAR = {"BASH_ENV","ENV","SHELLOPTS","BASHOPTS","PS4","PROMPT_COMMAND","BASH_XTRACEFD","IFS","PATH","LD_PRELOAD"}
s = sys.argv[1]
s = s.replace("\"", " ").replace("\x27", " ")
s = re.sub(r"[0-9]*[<>]&[0-9-]+", " ", s)
s = re.sub(r"[0-9]*>>?\s*/dev/null", " ", s)
segs, cur, depth = [], "", 0
for ch in s:
    if ch in "|&;\n`{}<>":
        segs.append((cur, False)); cur = ""
    elif ch == "(":
        depth += 1; segs.append((cur, False)); cur = ""
    elif ch == ")":
        if depth > 0:
            depth -= 1; segs.append((cur, False))
        else:
            segs.append((cur, True))
        cur = ""
    else:
        cur += ch
segs.append((cur, False))
def unsafe(w):
    i = 0
    assigned = False
    while i < len(w):
        t = w[i]
        m = re.fullmatch(r"([A-Za-z_][A-Za-z0-9_]*)=\S*", t)
        if m:
            # BASH_ENV/ENV/SHELLOPTS... hacen que un bash hijo cargue o ejecute
            # stdin antes de su -c; se rechazan siempre, y cualquier asignacion
            # delante de bash/sh.
            if m.group(1) in DENYVAR:
                return True
            assigned = True
            i += 1; continue
        if t in SKIP:
            i += 1; continue
        if t in WHOLE:
            return False
        if t == "timeout":
            i += 1
            while i < len(w) and (w[i].startswith("-") or re.fullmatch(r"[0-9.]+[smhd]?", w[i])):
                i += 1
            continue
        if t in ("bash", "sh"):
            if assigned:
                return True
            if i + 1 < len(w) and w[i+1] == "-c":
                w = w[i+2:]; i = 0
                if not w: return True
                continue
            return True
        if t not in ALLOW:
            return True
        args = w[i+1:]
        # Estas ordenes evaluan como aritmetica (subindices a[$(...)]) lo que
        # reciben en comparaciones numericas, -v/-R y printf -v.
        if t == "[[" and any(a in ARITH or a in VARTEST for a in args):
            return True
        if t in ("test", "[") and any(a in VARTEST for a in args):
            return True
        if t == "printf" and "-v" in args:
            return True
        # sort -o/--output escribe en disco; --compress-program ejecuta un programa.
        if t == "sort" and any(re.match(r"-[^-]*o|--(o|comp)", a) for a in args):
            return True
        return False
    return False
for seg, pattern in segs:
    if pattern: continue
    if unsafe(seg.split()): sys.exit(0)
sys.exit(1)
' "$1"
}

_llm_cmd_is_local() {
  local -a w; read -ra w <<<"$LLM_HEALER_LLM_CMD"
  local b="${w[0]:-}"; b="${b##*/}"
  case "$b" in
    ollama)
      # Modelos en la nube de ollama (sufijo -cloud / :cloud) o servidor remoto: no es local.
      [[ "$LLM_HEALER_LLM_CMD" == *-cloud* || "$LLM_HEALER_LLM_CMD" == *:cloud* ]] && return 1
      local h="${OLLAMA_HOST:-}"
      h="${h#*://}"; h="${h%%/*}"
      # Coincidencia del host completo (IP o nombre) con puerto opcional: un
      # prefijo como 127.0.0.1.nip.io o 0.0.0.0.evil.example no es local.
      [[ -z "$h" || "$h" == "::1" ]] && return 0
      [[ "$h" =~ ^(localhost|127\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|0\.0\.0\.0|\[::1\])(:[0-9]+)?$ ]] && return 0
      return 1 ;;
    llama-cli|llama-server|llamafile|llama.cpp) return 0 ;;
    *) return 1 ;;
  esac
}

# Nivel de dato normalizado (minusculas, sin espacios). Vacio = sin declarar.
_data_level() {
  local l="${LLM_HEALER_DATA_LEVEL:-}"
  l="${l,,}"; l="${l//[[:space:]]/}"
  printf '%s' "$l"
}

_record_stat() {
  local healed="$1" attempts="$2" runner="$3"
  mkdir -p "$(dirname "$LLM_HEALER_STATS_FILE")" 2>/dev/null || true
  local ts; ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
  # Los datos van por argv: nunca dentro de una plantilla JSON (lint-dato-en-filtro).
  python3 -I -c 'import json,sys
ts,healed,attempts,runner=sys.argv[1:]
print(json.dumps({"ts":ts,"healed":json.loads(healed),"attempts":json.loads(attempts),"runner":runner},separators=(",",":")))' \
    "$ts" "$healed" "$attempts" "$runner" \
    >> "$LLM_HEALER_STATS_FILE" 2>/dev/null || true
}

# Public: heal_run <query> <runner_cmd> <heal_prompt_template>
#   - <runner_cmd> is the shell command that consumes the query on stdin
#     and returns 0 on success / non-zero on failure with error to stderr
#   - <heal_prompt_template> contains placeholders:
#       {original_query} → original input
#       {error}          → captured stderr from last failed attempt
#       {attempt}        → 1-based attempt number
heal_run() {
  local query="$1" runner="$2" tpl="${3:-}"
  [[ -z "$query"  ]] && { echo "ERROR: heal_run requires <query>" >&2; return 2; }
  [[ -z "$runner" ]] && { echo "ERROR: heal_run requires <runner_cmd>" >&2; return 2; }
  if [[ -z "$tpl" ]]; then
    tpl='The previous attempt failed with this error:
{error}

Original input was:
{original_query}

This is attempt {attempt}. Produce a corrected version that addresses the error. Return ONLY the corrected query/code, no commentary.'
  fi

  if _runner_executes_stdin "$runner"; then
    echo "ERROR: runner '${runner%% *}' ejecutaria la salida del modelo como codigo; usa un ejecutor que trate stdin como datos" >&2
    _record_stat "false" 0 "${runner%% *}"
    return 2
  fi

  local current="$query"
  local last_stderr=""
  local attempt=0
  while (( attempt < LLM_HEALER_MAX_ATTEMPTS )); do
    attempt=$((attempt + 1))
    _dbg "attempt ${attempt}/${LLM_HEALER_MAX_ATTEMPTS}"
    local stdout stderr_file rc
    stderr_file=$(mktemp)
    stdout=$(printf '%s' "$current" | bash -c "$runner" 2>"$stderr_file")
    rc=$?
    last_stderr=$(cat "$stderr_file" 2>/dev/null || true)
    rm -f "$stderr_file"
    if (( rc == 0 )); then
      printf '%s' "$stdout"
      _record_stat "true" "$attempt" "${runner%% *}"
      return 0
    fi
    _dbg "attempt ${attempt} failed rc=${rc} err=${last_stderr:0:200}"
    if (( attempt >= LLM_HEALER_MAX_ATTEMPTS )); then
      break
    fi
    case "$(_data_level)" in
      ""|n1|n2) ;;
      *)
        if ! _llm_cmd_is_local; then
          echo "ERROR: datos ${LLM_HEALER_DATA_LEVEL} (N3+ o nivel no reconocido): heal solo con proveedor local; sin egress" >&2
          _record_stat "false" "$attempt" "${runner%% *}"
          return 1
        fi ;;
    esac
    # Build heal prompt and ask the LLM for a corrected query
    local heal_prompt
    heal_prompt="${tpl//\{error\}/$last_stderr}"
    heal_prompt="${heal_prompt//\{original_query\}/$query}"
    heal_prompt="${heal_prompt//\{attempt\}/$((attempt+1))}"
    local healed
    healed=$(printf '%s' "$heal_prompt" | bash -c "$LLM_HEALER_LLM_CMD" 2>/dev/null || true)
    if [[ -z "$healed" ]]; then
      _dbg "LLM produced empty heal — aborting"
      break
    fi
    current="$healed"
  done
  echo "$last_stderr" >&2
  _record_stat "false" "$attempt" "${runner%% *}"
  return 1
}

# Public: heal_stats — print recovery rate from stats file
heal_stats() {
  if [[ ! -f "$LLM_HEALER_STATS_FILE" ]]; then
    echo "no stats yet"
    return 0
  fi
  python3 - "$LLM_HEALER_STATS_FILE" <<'PY'
import json, sys
from collections import Counter
c = Counter()
total = 0
with open(sys.argv[1]) as f:
    for line in f:
        try:
            d = json.loads(line)
            total += 1
            if d.get("healed") is True or d.get("healed") == "true":
                c["healed"] += 1
            else:
                c["failed"] += 1
        except Exception:
            continue
healed = c["healed"]
failed = c["failed"]
if total == 0:
    print("no parseable stats")
else:
    rate = (healed / total) * 100
    print(f"total={total} healed={healed} failed={failed} recovery={rate:.1f}%")
PY
}

# CLI entrypoint when invoked directly (not sourced)
# `${BASH_SOURCE[0]}` equals `$0` when this script is the entrypoint.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  CMD="${1:-}"
  shift || true
  case "$CMD" in
    --help|-h|help)
      sed -n '2,28p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    stats) heal_stats; exit 0 ;;
    run|"")
      QUERY=""; RUNNER=""; TPL=""
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --query)            QUERY="${2:?}"; shift 2 ;;
          --runner)           RUNNER="${2:?}"; shift 2 ;;
          --prompt-template)  TPL="${2:?}"; shift 2 ;;
          *) echo "Unknown flag: $1" >&2; exit 2 ;;
        esac
      done
      [[ -z "$QUERY"  ]] && { echo "ERROR: --query required" >&2; exit 2; }
      [[ -z "$RUNNER" ]] && { echo "ERROR: --runner required" >&2; exit 2; }
      heal_run "$QUERY" "$RUNNER" "$TPL"
      exit $?
      ;;
    *) echo "Unknown subcommand: $CMD" >&2; exit 2 ;;
  esac
fi
