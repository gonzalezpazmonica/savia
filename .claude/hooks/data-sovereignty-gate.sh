#!/usr/bin/env bash
# data-sovereignty-gate.sh — Savia Shield unified gate hook (-e omitted: grep returns 1)
# Profile tier: security
set -uo pipefail
_DSG_T0=$SECONDS
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
# Binarios solo de directorios del sistema no escribibles: un jq plantado en ~/.local/bin que salía 0
# sin imprimir nada desactivaba el gate. Sin la librería no se puede garantizar: fallo cerrado.
# shellcheck source=/dev/null
source "$LIB_DIR/safe-env.sh" 2>/dev/null || { echo "BLOQUEADO [Savia Shield]: falta lib/safe-env.sh; no se puede evaluar." >&2; exit 2; }
savia_safe_path

# Los bloqueos anteriores a block_fallback también quedan en el registro. $1 motivo, $2 destino.
_dsg_log() {
  local log="${CLAUDE_PROJECT_DIR:-$(pwd)}/output/data-sovereignty-audit.jsonl"
  mkdir -p "${log%/*}" 2>/dev/null
  # El destino es dato ajeno: jq lo escapa. Sin jq queda constancia del bloqueo, sin datos.
  jq -cn --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")" \
    --arg reason "$1" --arg file "${2:-}" \
    '{ts:$ts,layer:"hook",verdict:"BLOCKED",reason:$reason,file:$file}' >> "$log" 2>/dev/null \
    || echo '{"layer":"hook","verdict":"BLOCKED","reason":"registro_sin_jq"}' >> "$log" 2>/dev/null
}

# El arnés mata el hook a los 15 s (settings.json) y un hook muerto NO bloquea: el hook se vigila solo,
# se corta a los 14 s y bloquea.
if [[ "${1:-}" != "--vigilado" ]]; then
  # «command»: sin un timeout de confianza, safe-env.sh define una función «timeout» que no corta nada.
  if command timeout --version >/dev/null 2>&1; then
    _dsg_w=(timeout -k 0.5 14)
  elif command -v python3 >/dev/null 2>&1; then
    _dsg_w=(python3 -I -c 'import os, signal, subprocess, sys
p = subprocess.Popen(sys.argv[2:], start_new_session=True)
try:
    rc = p.wait(timeout=float(sys.argv[1]))
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
    sys.exit(124)
sys.exit(rc if rc >= 0 else 128 - rc)' 14)
  else
    echo "BLOQUEADO [Savia Shield]: sin timeout ni python3 no hay plazo propio; no se puede evaluar." >&2
    exit 2
  fi
  _dsg_rc=0
  # El hijo apunta aquí el destino y si está clasificando, para que el corte pueda decirlo.
  _dsg_stage=$(mktemp 2>/dev/null) || _dsg_stage=""
  "${_dsg_w[@]}" "${BASH:-bash}" "${BASH_SOURCE[0]}" --vigilado "$_dsg_stage" || _dsg_rc=$?
  _dsg_file="" _dsg_last=""
  if [[ -n "$_dsg_stage" && -f "$_dsg_stage" ]]; then
    { IFS= read -r _dsg_file; while IFS= read -r _dsg_l; do _dsg_last="$_dsg_l"; done; } < "$_dsg_stage"
    rm -f "$_dsg_stage"
  fi
  if [[ $_dsg_rc -eq 124 || $_dsg_rc -eq 137 ]]; then
    if [[ "$_dsg_last" == "clasificando" ]]; then
      echo "BLOQUEADO [Savia Shield]: el contenido entero no se pudo clasificar en el tiempo del control (14 s); no se deja pasar a medias. Parte la escritura en trozos más pequeños." >&2
    else
      echo "BLOQUEADO [Savia Shield]: no se pudo inspeccionar el contenido entero en 14 s; no se deja pasar sin mirarlo. Parte la escritura en trozos más pequeños." >&2
    fi
    _dsg_log watchdog_deadline "$_dsg_file"
    exit 2
  fi
  exit "$_dsg_rc"
fi
_DSG_STAGE="${2:-}"
_dsg_mark() { [[ -z "$_DSG_STAGE" ]] || printf '%s\n' "$1" >> "$_DSG_STAGE"; }

if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "security"
fi

# Desactivar en entornos sin proyectos privados
[[ "${SAVIA_SHIELD_ENABLED:-true}" == "false" ]] && exit 0

SHIELD_PORT="${SAVIA_SHIELD_PORT:-8444}"
SHIELD_URL="http://127.0.0.1:${SHIELD_PORT}"
PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
AUDIT_LOG="$PROJECT_DIR/output/data-sovereignty-audit.jsonl"
mkdir -p "$(dirname "$AUDIT_LOG")" 2>/dev/null

# Read hook input from stdin
INPUT=""
if [[ ! -t 0 ]]; then
  if command timeout --version >/dev/null 2>&1; then
    _dsg_rc=0
    INPUT=$(timeout 3 cat 2>/dev/null) || _dsg_rc=$?
    if [[ $_dsg_rc -eq 124 ]]; then
      echo "BLOQUEADO [Savia Shield]: la entrada no llegó entera a tiempo; no se puede evaluar." >&2
      _dsg_log input_incomplete
      exit 2
    fi
  else
    INPUT=$(cat 2>/dev/null) || true
  fi
fi
[[ -z "$INPUT" ]] && exit 0

# Sin un jq de confianza que responda, ninguna extracción es fiable: fallo cerrado.
if ! savia_jq_ok; then
  echo "BLOQUEADO [Savia Shield]: jq no disponible en un directorio de confianza ($PATH); no se puede evaluar. Si jq está instalado en un directorio del usuario (macOS con Homebrew), la operadora puede fijar SAVIA_TRUSTED_BIN_DIRS." >&2
  exit 2
fi

# Load auth token
SHIELD_TOKEN=""
[[ -f "$HOME/.savia/shield-token" ]] && SHIELD_TOKEN=$(cat "$HOME/.savia/shield-token" 2>/dev/null)
TOKEN_HEADER=""
[[ -n "$SHIELD_TOKEN" ]] && TOKEN_HEADER="-H X-Shield-Token:$SHIELD_TOKEN"

# Extract file path FIRST — skip private destinations before any scanning
# Mismo criterio que lib/hook-input.sh (SE-453): si parece JSON y no se puede leer, fallo cerrado;
# texto plano no trae ruta ni contenido que evaluar.
if ! FILE_PATH=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // .tool_input.path // empty' 2>/dev/null); then
  _trimmed="${INPUT#"${INPUT%%[![:space:]]*}"}"
  if [[ "$_trimmed" == \{* || "$_trimmed" == \[* ]]; then
    echo "BLOQUEADO [Savia Shield]: entrada del hook malformada; no se puede evaluar." >&2
    exit 2
  fi
  exit 0
fi
[[ -z "$FILE_PATH" ]] && exit 0
_dsg_mark "$FILE_PATH"
TOOL_NAME=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)

# Destino N3/N4 (local protegido): en estos destinos los nombres propios son
# legítimos (CRIT-001: nada N3+ sale del workspace; escribirlos localmente es el
# uso previsto). Detectamos por path (vaults/labs) o por tool de vault (MCP).
is_protected_tier_dest() {
  case "$1" in
    # El nombre del directorio no basta (docs/labs/ versionado es público): solo es protegido si
    # git lo ignora o está fuera de todo repo, igual que la exención de projects/.
    */vaults/*|vaults/*|*/labs/*|labs/*) dest_is_git_ignored "$1" && return 0 ;;
  esac
  case "$TOOL_NAME" in
    *vault_write*|*vault*) return 0 ;;
  esac
  return 1
}

# Normalize path (resolve ../ traversal + Windows backslashes)
NORM_PATH="$FILE_PATH"
if command -v python3 >/dev/null 2>&1; then
  NORM_PATH=$(python3 -c "import os,sys;print(os.path.normpath(sys.argv[1]).replace(chr(92),'/'))" "$FILE_PATH" 2>/dev/null) || NORM_PATH="$FILE_PATH"
fi
# Todas las exenciones por ruta (tests/hooks, .opencode/*, privados, shield, git-ignorados) se juzgan
# sobre el destino real: un symlink bajo una ruta exenta, o ignorado por git, hacia un fichero público
# versionado no hereda la exención (git check-ignore y los case juzgan la ruta léxica). Si no se puede
# resolver (sin realpath ni python3, o cadena de enlaces sin fin) la ruta no casa con ninguna exención.
case "$NORM_PATH" in /*) _dsg_in="$NORM_PATH" ;; *) _dsg_in="$PWD/$NORM_PATH" ;; esac
if command -v realpath >/dev/null 2>&1; then
  NORM_PATH=$(realpath -m -- "$_dsg_in" 2>/dev/null) || NORM_PATH="/__enlaces_sin_resolver__/destino"
elif command -v python3 >/dev/null 2>&1; then
  NORM_PATH=$(python3 -c "import os,sys;print(os.path.realpath(sys.argv[1]))" "$_dsg_in" 2>/dev/null) || NORM_PATH="/__enlaces_sin_resolver__/destino"
else
  NORM_PATH="/__enlaces_sin_resolver__/destino"
fi

# Skip private destinations — BEFORE daemon call (N4/N4b never scanned)
# Includes tenant paths (SE-002: tenants/ are N4-isolated per tenant)
# Includes hook self-edits and BATS tests for hooks (infrastructure code,
# not leak targets — they legitimately contain hook tokens, regex patterns,
# and field names that Presidio mis-classifies as PII).
#
# El nombre del directorio no basta: en el repo público hay más de 1600 ficheros versionados bajo
# projects/. Dentro de un repo git el destino solo es privado si git lo ignora (un fichero versionado
# nunca lo está); fuera de todo repo se conserva la exención por patrón. Sin git de confianza no se
# puede saber: se escanea. git corre sin configuración global ni del sistema (un ~/.gitconfig roto, que
# el agente puede escribir, hacía fallar rev-parse) y en inglés: solo «not a git repository» cuenta
# como fuera de repo; cualquier otro error escanea.
_dsg_git() {
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_COUNT=0 GIT_CONFIG_PARAMETERS= \
    LC_ALL=C LANGUAGE= git "$@"
}
dest_is_git_ignored() {
  local p="$1" abs dir
  case "$p" in /*) abs="$p" ;; *) abs="$PWD/$p" ;; esac
  dir=$(dirname "$abs")
  while [[ ! -d "$dir" && "$dir" != "/" ]]; do dir=$(dirname "$dir"); done
  # Solo lo que ignora el propio repo (sin ignore global ni GIT_* heredadas); fuera de todo repo, exención
  # por patrón; sin git o con otro error: escanear (revisión #1698 r1, P2-3).
  case "$(savia_git_repo_state "$dir" "$abs")" in ignored|norepo) return 0 ;; *) return 1 ;; esac
}
case "$NORM_PATH" in
  */projects/*|projects/*|*/tenants/*|tenants/*|*.local.*|*/output/*|*private-agent-memory*|*/config.local/*|*/.savia/*|*/.claude/sessions/*|*settings.local.json*)
    dest_is_git_ignored "$NORM_PATH" && exit 0 ;;
esac

# Exenciones de infraestructura (hooks, plugins, tests de hooks, scripts del propio shield): solo valen
# relativas a la raíz del repo del destino. Con `*tests/hooks/*` un fichero público docs/tests/hooks/x.md,
# o docs/scripts/data-sovereignty-x.md, saltaba todo el escaneo. Sin raíz conocida: ninguna exención.
dest_repo_rel() {
  local abs="$1" root top
  for root in "$(realpath -m -- "${PROJECT_DIR:-/}" 2>/dev/null)" \
              "$(_dsg_git -C "$(dirname "$abs")" rev-parse --show-toplevel 2>/dev/null)"; do
    [[ -n "$root" && "$root" != "/" ]] || continue
    top="${root%/}/"
    if [[ "$abs" == "$top"* ]]; then printf '%s' "${abs#"$top"}"; return 0; fi
  done
  return 1
}
DEST_REL=$(dest_repo_rel "$NORM_PATH") || DEST_REL=""
case "$DEST_REL" in
  .opencode/hooks/*|.opencode/plugins/*|tests/hooks/*) exit 0 ;;  # SE-221: infra, igual semantica que hooks/
esac

# Ficheros públicos de proyectos de producto (projects/<x>/ versionado): sus tests y docs usan IPs de
# LAN como datos de ejemplo; ahí una IP interna avisa en vez de bloquear. Las credenciales bloquean igual.
# Solo $PROJECT_DIR/projects/ (ruta relativa resuelta desde $PWD): docs/projects/ u otro repo con un
# directorio projects/ no rebajan nada.
IN_PUBLIC_PROJECT=false
case "$NORM_PATH" in /*) _dsg_abs="$NORM_PATH" ;; *) _dsg_abs="$PWD/$NORM_PATH" ;; esac
case "$_dsg_abs" in "${PROJECT_DIR%/}"/projects/*) IN_PUBLIC_PROJECT=true ;; esac

# Contenido COMPLETO: antes se recortaba a 20 000 caracteres y un secreto
# colocado después pasaba. Las regex deterministas recorren todo; solo el clasificador usa un tramo.
if ! CONTENT=$(printf '%s' "$INPUT" | jq -r '.tool_input.content // .tool_input.new_string // ""' 2>/dev/null); then
  echo "BLOQUEADO [Savia Shield]: no se pudo extraer el contenido; no se puede evaluar." >&2
  exit 2
fi

# Try daemon /gate (fast path: one HTTP call does everything)
# El daemon no autentica a quien responde en su puerto y exime projects/ por
# nombre. Por eso su permiso (o sus rebajas SH01 y N3/N4) no termina aquí: las comprobaciones
# deterministas de secretos de abajo se aplican siempre; solo el clasificador se omite, porque el
# daemon ya clasifica. Su BLOCK sí es definitivo.
DAEMON_DECIDED=false
# Cuando Shield no puede analizar bien, en destinos públicos bloquea y explica (2026-12-23).
# En los destinos protegidos N3/N4 se sigue permitiendo lo que ya se permitía.
IS_PUBLIC_DEST=true
is_protected_tier_dest "$NORM_PATH" && IS_PUBLIC_DEST=false
# Plazo vencido o petición por encima del máximo del daemon.
UNREVIEWABLE=false
SHIELD_MAX_BYTES=1048576
if curl -sf --max-time 2 "$SHIELD_URL/health" >/dev/null 2>&1; then
  # -f: un 403 (token ausente o distinto) o un 500 deja RESULT vacío.
  # El cuerpo va por la entrada estándar: como argumento, por encima de 131072 bytes curl no
  # llegaba a ejecutarse, /gate no se llamaba y el contenido caía al respaldo, que no tiene NER.
  RESULT=""
  CURL_RC=0
  # LC_ALL=C: longitud en bytes, que es lo que cuenta el daemon.
  if (( $(LC_ALL=C; printf '%s' "${#INPUT}") > SHIELD_MAX_BYTES )); then
    UNREVIEWABLE=true
  else
    RESULT=$(printf '%s' "$INPUT" | curl -sf --max-time 10 \
      -X POST "$SHIELD_URL/gate" \
      -H "Content-Type: application/json" \
      $TOKEN_HEADER \
      --data-binary @- 2>/dev/null) || { CURL_RC=$?; RESULT=""; }
    # 28: curl agotó su plazo.
    (( CURL_RC == 28 )) && UNREVIEWABLE=true
  fi
  # Solo un veredicto ALLOW/BLOCK válido decide (PR #1672 P1-1). Cualquier otra
  # respuesta (error HTTP, JSON sin veredicto, cuerpo no JSON) cae al fallback.
  VERDICT=$(printf '%s' "$RESULT" | jq -r 'if type=="object" then (.verdict // "") else "" end' 2>/dev/null) || VERDICT=""

  if [[ "$VERDICT" == "ALLOW" || "$VERDICT" == "BLOCK" ]]; then
    if [[ "$VERDICT" == "BLOCK" ]]; then
      # SPEC-SH01: code-pattern allowlist override
      # If BLOCK was caused only by code-like tokens (kwargs, method names,
      # framework types) in a script file, downgrade to WARN.
      SH01_ALLOW=false
      # Falta un modelo de nombres: en destino protegido la marca no cuenta.
      if [[ "$IS_PUBLIC_DEST" != "true" ]] && FILTERED=$(printf '%s' "$RESULT" | jq -ce '
          select(any(.entities[]?; .type == "NER_MODEL_MISSING"))
          | .entities |= map(select(.type != "NER_MODEL_MISSING"))' 2>/dev/null); then
        RESULT="$FILTERED"
        if printf '%s' "$RESULT" | jq -e 'any(.entities[]?; (.action // "BLOCK") == "BLOCK") | not' >/dev/null 2>&1; then
          DAEMON_DECIDED=true
        fi
      fi
      case "$NORM_PATH" in
        *.py|*.sh|*.ps1|*.js|*.mjs|*.ts|*.tsx|*.tool|*/scripts/*|*/hooks/*|*/tools/*|*/tests/*)
          # SE-453 S6: cada patrón casa con la entidad ENTERA, solo tipos NER de nombre y fail-closed
          # (scripts/lib/sh01-code-allowlist.sh). Sin la librería no hay rebaja: el BLOCK se mantiene.
          SH01_LIB="$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/sh01-code-allowlist.sh"
          # SE-453 S27: nombre de organizacion con forma de namespace (Amazon.com, Acme.org):
          # mayuscula inicial + sufijo TLD. Nunca cuenta como codigo. Excepcion: namespaces
          # reales System.*.IO / System.*.Net y Microsoft|Azure.*.AI / .App.
          ORG_TLD=$(printf '%s' "$RESULT" | jq -r '.entities[]?.text // empty' 2>/dev/null \
            | grep -E '^[A-Z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+)*\.[A-Za-z]+$' \
            | grep -iE '\.(com|org|net|io|co|es|eu|ai|dev|app|info|biz|edu|gov)$' \
            | grep -vE '^System(\.[A-Za-z_][A-Za-z0-9_-]*)*\.(IO|Net)$' \
            | grep -vE '^(Microsoft|Azure)(\.[A-Za-z_][A-Za-z0-9_-]*)*\.(AI|App)$')
          # shellcheck source=/dev/null
          if [[ -z "$ORG_TLD" && -f "$SH01_LIB" ]] && source "$SH01_LIB" && sh01_all_code_like "$RESULT"; then
            SH01_ALLOW=true
          fi
          ;;
      esac
      if [[ "$SH01_ALLOW" == "true" ]]; then
        echo "WARNING [Savia Shield SH01]: code-token allowlist override en $FILE_PATH" >&2
        echo "$RESULT" | jq -c '. + {ts:now|todate,layer:"gate",override:"sh01_allowlist"}' >> "$AUDIT_LOG" 2>/dev/null
        DAEMON_DECIDED=true
      fi
      # N3/N4 (destino local protegido): permitir nombres propios, mantener
      # bloqueo de credenciales/identificadores (CREDIT_CARD, EMAIL, PHONE,
      # NATIONAL_ID, IBAN, KEY/TOKEN/SECRET, URL...). Solo se relaja si TODAS
      # las entidades son tipo nombre (PERSON/ORG/LOC/GPE/DATE/TIME/...).
      if [[ "$DAEMON_DECIDED" != "true" ]] && is_protected_tier_dest "$NORM_PATH"; then
        NAME_TYPES="^(PERSON|PERSON_ES|ORG|ORGANIZATION|LOCATION|GPE|DATE|TIME|NRP|EVENT|PRODUCT|WORK_OF_ART|MISC|LAW|LANGUAGE|ORDINAL|CARDINAL|QUANTITY|PERCENT|MONEY)$"
        BAD_TYPE=$(echo "$RESULT" | jq -r '[.entities[].type] | unique[]' 2>/dev/null \
          | grep -viE "$NAME_TYPES" | grep -v '^$' | head -1)
        if [[ -z "$BAD_TYPE" ]]; then
          echo "WARNING [Savia Shield]: nombres propios permitidos en destino N3/N4 ($FILE_PATH)" >&2
          echo "$RESULT" | jq -c '. + {ts:now|todate,layer:"gate",override:"n3n4_names"}' >> "$AUDIT_LOG" 2>/dev/null
          DAEMON_DECIDED=true
        fi
      fi
      if [[ "$DAEMON_DECIDED" != "true" ]]; then
        # Un fallo del analizador no es un hallazgo: cada uno con su mensaje.
        FINDINGS=$(printf '%s' "$RESULT" | jq -r '.entities[]?
          | select((.type | IN("NER_MODEL_MISSING","NER_INCOMPLETE") | not) and (.action // "BLOCK") == "BLOCK")
          | "  [\(.type)] \(.text)"' 2>/dev/null)
        FAILURES=$(printf '%s' "$RESULT" | jq -r '.entities[]?.type
          | select(. == "NER_MODEL_MISSING" or . == "NER_INCOMPLETE")' 2>/dev/null)
        MISSING=$(printf '%s' "$RESULT" | jq -r '.missing_models // [] | join(" ")' 2>/dev/null)
        if [[ -n "$FINDINGS" || -z "$FAILURES" ]]; then
          printf '%s\n' "$FINDINGS" | head -5 >&2
          echo "BLOQUEADO [Savia Shield]: PII detectado en fichero publico" >&2
        fi
        if [[ -n "$MISSING" ]]; then
          echo "BLOQUEADO [Savia Shield]: no se puede revisar, falta el modelo de nombres en inglés $MISSING. Instálalo con «python3 -m spacy download $MISSING» y reinicia el daemon de Shield. No es un hallazgo en tu contenido." >&2
        fi
        if [[ "$FAILURES" == *NER_INCOMPLETE* ]]; then
          echo "BLOQUEADO [Savia Shield]: [NER_INCOMPLETE] el analizador falló o no terminó; no se ha podido revisar. No es un hallazgo en tu contenido." >&2
        fi
        echo "$RESULT" | jq -c '. + {ts:now|todate,layer:"gate"}' >> "$AUDIT_LOG" 2>/dev/null
        exit 2
      fi
    fi
    # Un ALLOW/WARN del daemon nunca omite el clasificador local: el daemon no se autentica y
    # cualquier proceso en su puerto puede responder ALLOW (P1 fusion8). Solo su BLOCK es definitivo.
  fi
  [[ "$UNREVIEWABLE" == "true" ]] || echo "WARNING [Savia Shield]: el daemon no dio veredicto válido (¿token?); se aplica el fallback regex" >&2
fi

# Deterministic layer (daemon down, or daemon allowed): inline regex (path + private skip already done above)
# Whitelist specific sovereignty/shield files
case "$DEST_REL" in
  scripts/data-sovereignty*|scripts/ollama-classify*|scripts/shield-ner*|scripts/savia-shield*|scripts/pre-commit-sovereignty*|scripts/sovereignty-classify*|tests/test-data-sovereignty*|docs/propuestas/SE-314*|config/telemetry-*|config/classifier/*|config/sovereignty-thresholds.yaml) exit 0 ;;
  .claude/hooks/data-sovereignty*|.claude/hooks/ollama-classify*|.claude/hooks/shield-ner*|hooks/data-sovereignty*|hooks/ollama-classify*|hooks/shield-ner*) exit 0 ;;
esac

# Helper: block and log
block_fallback() {
  local reason="$1"
  echo "BLOQUEADO [fallback]: ${reason} en $FILE_PATH" >&2
  # La ruta es dato ajeno: jq la escapa. Si el registro falla, el bloqueo se mantiene.
  jq -cn --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")" \
    --arg reason "$reason" --arg file "$FILE_PATH" \
    '{ts:$ts,layer:"fallback",verdict:"BLOCKED",reason:$reason,file:$file}' >> "$AUDIT_LOG" 2>/dev/null
  exit 2
}

# Público y sin análisis posible: bloquea ya, sin agotar el plazo del propio hook.
if [[ "$UNREVIEWABLE" == "true" && "$IS_PUBLIC_DEST" == "true" ]]; then
  # 28: venció el plazo de curl; no prueba que el fichero sea grande.
  if (( ${CURL_RC:-0} == 28 )); then
    echo "BLOQUEADO [Savia Shield]: el daemon de Shield no respondió dentro del plazo y no se ha podido revisar. Reintenta. Si vuelve a pasar, el daemon va lento o el fichero es demasiado grande para revisarlo a tiempo: Pártelo en ficheros más pequeños si es grande. No es un hallazgo en tu contenido." >&2
  else
    echo "BLOQUEADO [Savia Shield]: el fichero es demasiado grande para revisarlo. Pártelo en ficheros más pequeños y vuelve a escribirlos. No es un hallazgo en tu contenido." >&2
  fi
  block_fallback "content_unreviewable"
fi

# has_match <texto> <opciones y patrón de grep>. grep -c capturado lee toda la entrada: con -q salía al
# primer acierto, echo recibía SIGPIPE y pipefail convertía el acierto en «no hay» (SC2337). Un error
# de grep bloquea.
has_match() {
  local text="$1" n rc=0
  shift
  n=$(printf '%s\n' "$text" | grep -c "$@") || rc=$?
  (( rc > 1 )) && block_fallback "regex_check_failed"
  return "$rc"
}

# NFKC normalize content if python3 available (catches fullwidth digits)
NORM_CONTENT="$CONTENT"
if command -v python3 >/dev/null 2>&1; then
  NORM_CONTENT=$(printf '%s' "$CONTENT" | python3 -c "import sys,unicodedata;print(unicodedata.normalize('NFKC',sys.stdin.read()))" 2>/dev/null) || NORM_CONTENT="$CONTENT"
fi

# Las búsquedas de abajo van por has_match, nunca por tubería a grep -q: con pipefail, grep -q
# cerraba al acertar, el productor moría por SIGPIPE y un secreto al principio de un texto de más de
# 64 KB no bloqueaba.
# Cross-write: if file exists, combine existing + new content for split detection
CROSSWRITE_PAT='Server=.*[Pp]assword=|[Pp]assword=.*Server='
if [[ -f "$FILE_PATH" ]]; then
  # Fichero entero: con head -c 10000 la mitad escrita antes de ese punto no se cruzaba.
  EXISTING=$(cat -- "$FILE_PATH" 2>/dev/null) || true
  if [[ -n "$EXISTING" ]]; then
    COMBINED="${EXISTING} ${NORM_CONTENT}"
    if has_match "$COMBINED" -iE "$CROSSWRITE_PAT"; then
      block_fallback "split_write"
    fi
  fi
fi

# Base64 fragmentado (auditoría Codex 2026-12-11, P1): un secreto partido en escrituras de base64
# corto (<40 caracteres) solo se recompone al juzgar lo que QUEDA en el fichero, y su texto decodificado
# no llegaba al clasificador (el bruto no pasa de 50 caracteres). Se decodifica todo bloque de 24+
# caracteres del contenido nuevo y del contenido RESULTANTE (revisión r1): en Write, el contenido nuevo
# (reemplaza el fichero); en Edit, el fichero con old_string→new_string (todas las apariciones con
# replace_all), también con los espacios de cada costura quitados (izquierda, derecha y ambos lados).
# Si un Edit no se puede calcular (old_string ausente del fichero, o más de 200 apariciones) se bloquea. El texto decodificado va DELANTE del bruto (detrás, el
# relleno lo empujaba fuera del primer tramo del clasificador). No se recorta nada.
CLASSIFY_INPUT="$NORM_CONTENT"
if command -v python3 >/dev/null 2>&1; then
  _frag_in=$(mktemp 2>/dev/null) || block_fallback "base64_fragments_failed"
  printf '%s' "$INPUT" > "$_frag_in"
  FRAG_RC=0
  FRAG_TEXT=$(python3 -I -c '
import base64, json, os, re, sys, unicodedata
ti = (json.load(open(sys.argv[1], encoding="utf-8")).get("tool_input") or {})
content = ti.get("content", ti.get("new_string", "")) or ""
old_s = ti.get("old_string")
# Saltos normalizados en los textos del Edit, como el fichero leído en modo texto y el gate TS.
lf = lambda s: s.replace("\r\n", "\n").replace("\r", "\n")
content = lf(content)
if isinstance(old_s, str):
    old_s = lf(old_s)
fp = sys.argv[2]
existing = ""
if os.path.isfile(fp):
    existing = open(fp, encoding="utf-8", errors="replace").read()
literals = [content]
if isinstance(old_s, str) and old_s and existing:
    first = existing.find(old_s)
    if first < 0:
        sys.exit(3)  # Edit que no se puede calcular
    if ti.get("replace_all") is True:
        pieces = existing.split(old_s)
    else:
        pieces = [existing[:first], existing[first + len(old_s):]]
    if len(pieces) - 1 > 200:
        sys.exit(3)  # demasiadas costuras para calcular lo que queda
    literals.append(content.join(pieces))
    # Variantes por costura: solo una ventana alrededor de la costura (un bloque de base64 no cruza
    # espacios en blanco). Copiar el fichero entero por costura agotaba el tiempo del hook (r2).
    W = 4096
    for k in range(len(pieces) - 1):
        prefix = pieces[k]
        j = k - 1
        while j >= 0 and len(prefix) < W:
            prefix = pieces[j] + content + prefix
            j -= 1
        prefix = prefix[-W:]
        suffix = pieces[k + 1]
        j = k + 2
        while j < len(pieces) and len(suffix) < W:
            suffix = suffix + content + pieces[j]
            j += 1
        suffix = suffix[:W]
        literals.append(prefix.rstrip() + content.lstrip() + suffix)
        literals.append(prefix + content.rstrip() + suffix.lstrip())
        literals.append(prefix.rstrip() + content.strip() + suffix.lstrip())
sources = [unicodedata.normalize("NFKC", x) for x in literals]
rx = re.compile(r"[A-Za-z0-9+/]{24,}={0,2}")
blobs = set()
for s in sources:
    blobs.update(rx.findall(s))
out = []
for b in sorted(blobs):
    s = b.rstrip("=")
    if len(s) % 4 == 1:
        s = s[:-1]
    try:
        txt = base64.b64decode(s + "=" * (-len(s) % 4)).decode("utf-8")
    except Exception:
        continue
    if len(txt) < 8:
        continue
    if sum(1 for c in txt if c >= " " or c in "\n\t") / len(txt) < 0.9:
        continue
    out.append(txt)
sys.stdout.write("\n".join(out))
' "$_frag_in" "$FILE_PATH" 2>/dev/null) || FRAG_RC=$?
  rm -f "$_frag_in"
  if [[ "$FRAG_RC" -eq 3 ]]; then
    block_fallback "edit_unresolvable"
  elif [[ "$FRAG_RC" -ne 0 ]]; then
    block_fallback "base64_fragments_failed"
  fi
  [[ -n "$FRAG_TEXT" ]] && CLASSIFY_INPUT="${FRAG_TEXT}"$'\n'"${NORM_CONTENT}"
fi

# Base64 decode check: find long base64 blobs and scan decoded content.
# Todos los bloques (con head -3 un secreto en el cuarto pasaba), en un único proceso: uno por bloque
# llevaba un lockfile grande o un relleno de miles de bloques hasta el timeout del hook (15 s).
B64_RE='[A-Za-z0-9+/]{40,}={0,2}'
B64_SECRET_RE='(jdbc:|mongodb|AKIA[0-9A-Z]{16})'
B64_MAX_LOOP=1000
B64_MAX_PY=20000   # la ruta Python es un proceso único: tope mucho mayor, pero finito
if command -v python3 >/dev/null 2>&1; then
  B64_VERDICT=$(printf '%s' "$NORM_CONTENT" | python3 -c '
import base64, binascii, re, sys
text = sys.stdin.read()
secret = re.compile(sys.argv[2], re.I)
limit = int(sys.argv[3])
blobs = set()
for m in re.finditer(sys.argv[1], text):
    blobs.add(m.group(0))
    if len(blobs) > limit:
        print("many")
        sys.exit(0)
for blob in blobs:
    s = blob.rstrip("=")
    if len(s) % 4 == 1:
        s = s[:-1]
    try:
        raw = base64.b64decode(s + "=" * (-len(s) % 4))
    except (binascii.Error, ValueError):
        continue
    if secret.search(raw.decode("latin-1")):
        print("hit")
        sys.exit(0)
print("ok")
' "$B64_RE" "$B64_SECRET_RE" "$B64_MAX_PY" 2>/dev/null) || B64_VERDICT=""
  case "$B64_VERDICT" in
    ok) ;;
    hit) block_fallback "base64_credential" ;;
    many) block_fallback "base64_too_many_blocks" ;;
    *) block_fallback "base64_check_failed" ;;
  esac
elif command -v base64 >/dev/null 2>&1; then
  # Sin python3 de confianza: un proceso por bloque, con tope. Por encima del tope se bloquea en vez de
  # arriesgarse a agotar el tiempo del hook.
  B64_BLOBS=$(echo "$NORM_CONTENT" | grep -oE "$B64_RE" | sort -u)
  B64_COUNT=$(printf '%s\n' "$B64_BLOBS" | grep -c .)
  if (( B64_COUNT > B64_MAX_LOOP )); then
    block_fallback "base64_too_many_blocks"
  fi
  for blob in $B64_BLOBS; do
    DECODED=$(echo "$blob" | base64 -d 2>/dev/null) || continue
    if has_match "$DECODED" -iE "$B64_SECRET_RE"; then
      block_fallback "base64_credential"
    fi
  done
fi

# Inline regex on normalized content
CRED_CONN='(jdbc:|mongodb[+]srv://)'
if has_match "$NORM_CONTENT" -iE "$CRED_CONN"; then
  block_fallback "connection_string"
elif has_match "$NORM_CONTENT" -iE "$CROSSWRITE_PAT"; then
  block_fallback "connection_string"
elif has_match "$NORM_CONTENT" -E "AKIA[0-9A-Z]{16}"; then
  block_fallback "aws_key"
elif has_match "$NORM_CONTENT" -E '(ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{82,})'; then
  block_fallback "github_token"
elif has_match "$NORM_CONTENT" -E 'sk-(proj-)?[A-Za-z0-9]{32,}'; then
  block_fallback "openai_key"
elif has_match "$NORM_CONTENT" -E 'sv=20[0-9]{2}-'; then
  block_fallback "azure_sas"
elif has_match "$NORM_CONTENT" -iE -- '-----BEGIN.*PRIV[AEIOU]*TE KEY-----'; then
  block_fallback "private_key"
elif has_match "$NORM_CONTENT" -E '(192\.168\.[0-9]+\.[0-9]+|10\.[0-9]+\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+)'; then
  if [[ "$IN_PUBLIC_PROJECT" == "true" ]]; then
    echo "WARNING [Savia Shield]: IP interna en $FILE_PATH (proyecto público; revisa que sea un dato de ejemplo)" >&2
  else
    block_fallback "internal_ip"
  fi
fi

# Layer 2: classification (SE-314) for long content that passed regex
# N1 destinations (public repo files) get WARN on AMBIGUOUS, not BLOCK.
# Only CONFIDENTIAL blocks N1 files (real secrets must never leak).
# SE-314 S5: usar sovereignty-classify.sh (determinista + umbral) en vez de
# ollama-classify.sh (binario no determinista). Decide por confidence.
IS_N1_DEST=false
case "$NORM_PATH" in
  */docs/*|*/.claude/rules/*|*/.opencode/skills/*|*/.opencode/agents/*|*/.opencode/commands/*|*/.opencode/hooks/*|*/scripts/*|*/tests/*|*/.github/*|*/CLAUDE.md|*/CHANGELOG.md|*/README*|*/public-agent-memory/*|docs/*|.claude/rules/*|.opencode/skills/*|.opencode/agents/*|.opencode/commands/*|.opencode/hooks/*|scripts/*|tests/*|.github/*|CLAUDE.md|CHANGELOG.md|README*|public-agent-memory/*) IS_N1_DEST=true ;;
esac

CLASSIFY="$PROJECT_DIR/scripts/sovereignty-classify.sh"
DECIDE="$PROJECT_DIR/scripts/sovereignty-decide.sh"
EMIT="$PROJECT_DIR/scripts/otel-emit.sh"
# Con el bash que ejecuta este hook: el primero del PATH de confianza puede ser otro (en macOS,
# /bin/bash 3.2, que no entiende ${x^^} y deja al clasificador sin salida).
HOOK_BASH="${BASH:-bash}"
# Con texto decodificado de base64 se clasifica siempre: con un contenido nuevo corto (o vacío, en un
# Edit que borra) la suma no pasaba de 50 y un secreto de 49 caracteres recompuesto no llegaba (r2).
if [[ ${#CLASSIFY_INPUT} -gt 50 || -n "${FRAG_TEXT:-}" ]]; then
  # Fail-closed (L10, F11): sin clasificador o decisor ejecutable = BLOCK.
  if [[ ! -x "$CLASSIFY" ]] || [[ ! -x "$DECIDE" ]]; then
    block_fallback "classifier_unavailable"
  fi
  CLASS_RC=0
  # El clasificador recibe el contenido ENTERO y lo recorre por tramos. Tiene lo que quede hasta los
  # 13 s (SOVEREIGNTY_DEADLINE, y timeout de GNU si lo hay); si no le llega, se bloquea.
  CLASS_LIMIT=()
  CLASS_LEFT=$(( 13 - (SECONDS - _DSG_T0) ))
  (( CLASS_LEFT < 1 )) && CLASS_LEFT=1
  if command timeout --version >/dev/null 2>&1; then
    CLASS_LIMIT=(timeout -k 1 "$CLASS_LEFT")
  fi
  _dsg_mark clasificando
  CLASS_OUT=$(printf '%s' "$CLASSIFY_INPUT" | SOVEREIGNTY_DEADLINE="$CLASS_LEFT" ${CLASS_LIMIT[@]+"${CLASS_LIMIT[@]}"} "$HOOK_BASH" "$CLASSIFY" --context-path "$NORM_PATH" 2>/dev/null) || CLASS_RC=$?
  _dsg_mark clasificado
  if [[ "$CLASS_RC" -eq 4 || "$CLASS_RC" -eq 124 || "$CLASS_RC" -eq 137 ]]; then
    echo "Savia Shield: el contenido entero no se pudo clasificar en el tiempo del control; no se deja pasar a medias. Parte la escritura en trozos más pequeños." >&2
    block_fallback "classifier_invalid_output"
  fi
  # Fail-closed (L10): fallo, sin salida o JSON inválido = BLOCK.
  if [[ "$CLASS_RC" -ne 0 ]] || [[ -z "$CLASS_OUT" ]] || ! echo "$CLASS_OUT" | jq -e . >/dev/null 2>&1; then
    block_fallback "classifier_invalid_output"
  fi
  # Fail-closed (L10, #1772): JSON válido no basta; el esquema exige label de la
  # lista cerrada y confidence numérica en [0,1]. {} o etiqueta ausente = BLOCK.
  if ! printf '%s' "$CLASS_OUT" | jq -e '
      type == "object"
      and (.label | type == "string" and IN("public","confidential","ambiguous"))
      and (.confidence | type == "number" and . >= 0 and . <= 1)' >/dev/null 2>&1; then
    block_fallback "classifier_invalid_schema"
  fi
  {
    DEST="n4"; [[ "$IS_N1_DEST" == "true" ]] && DEST="n1"
    DEC_RC=0
    DEC=$(printf '%s' "$CLASS_OUT" | "$HOOK_BASH" "$DECIDE" --dest "$DEST" 2>/dev/null) || DEC_RC=$?
    # Fail-closed (F11): el decisor sale con 1 cuando decide BLOCK (JSON válido);
    # cualquier otro código distinto de 0, o salida != 0 con otra acción, = BLOCK.
    if [[ "$DEC_RC" -ne 0 ]] && [[ "$(printf '%s' "$DEC" | jq -r 'if type == "object" then (.action // "") else "" end' 2>/dev/null)" != "BLOCK" ]]; then
      block_fallback "classifier_decider_failed"
    fi
    # Fail-closed (L10, auditoría Codex 2026-12-09): la respuesta del decisor se valida entera antes
    # de usar ninguno de sus campos: exactamente action, reason, label, confidence y hard_block,
    # con tipos y rangos; sin campos de más ni de menos, y hard_block=false salvo en BLOCK.
    if ! printf '%s' "$DEC" | jq -e '
        type == "object"
        and (keys == ["action","confidence","hard_block","label","reason"])
        and (.action | type == "string" and IN("ALLOW","WARN","BLOCK"))
        and (.reason | type == "string")
        and (.label | type == "string" and IN("public","confidential","ambiguous"))
        and (.confidence | type == "number" and . >= 0 and . <= 1)
        and (.hard_block | type == "boolean")
        and (.hard_block == false or .action == "BLOCK")' >/dev/null 2>&1; then
      block_fallback "classifier_decider_invalid_schema"
    fi
    # Fail-closed (L10): sin defecto permisivo; salida vacía, sin action o
    # desconocida se trata como BLOCK (ver rama final del case).
    ACTION=$(printf '%s' "$DEC" | jq -r 'if type == "object" then (.action // "") else "" end' 2>/dev/null) || ACTION=""
    REASON=$(printf '%s' "$DEC" | jq -r '.reason // ""' 2>/dev/null)
    LABEL=$(printf '%s' "$CLASS_OUT" | jq -r '.label // ""' 2>/dev/null)
    CONF=$(printf '%s' "$CLASS_OUT" | jq -r '.confidence // 0' 2>/dev/null)
    # Telemetría SE-313/SE-314: classifier.verdict|block
    if [[ -x "$EMIT" ]]; then
      if [[ "$ACTION" == "BLOCK" ]]; then
        "$EMIT" classifier.block agent_name=gate label="$LABEL" confidence="$CONF" reason="$REASON" \
          target="$NORM_PATH" retention_days=180 >/dev/null 2>&1 || true
      else
        "$EMIT" classifier.verdict agent_name=gate label="$LABEL" confidence="$CONF" action="$ACTION" \
          reason="$REASON" target="$NORM_PATH" retention_days=180 >/dev/null 2>&1 || true
      fi
    fi
    # Destino N3/N4 protegido (Labs/cúpulas, privados): solo se exime
    # confidential_high_confidence; hard_block_deterministic y las regex de
    # secretos de arriba siguen bloqueando. Nunca en un destino N1 (público).
    if [[ "$ACTION" == "BLOCK" && "$REASON" == "confidential_high_confidence" && "$IS_N1_DEST" != "true" ]] \
       && is_protected_tier_dest "$NORM_PATH"; then
      echo "WARNING [Savia Shield]: ${LABEL} (conf ${CONF}) en $FILE_PATH (destino protegido, permitido)" >&2
      jq -cn --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")" \
        --arg label "$LABEL" --arg conf "$CONF" --arg file "$FILE_PATH" \
        '{ts:$ts,layer:"fallback",verdict:"WARN",reason:"classifier_confidential_protected",dest:"protected",label:$label,confidence:$conf,file:$file}' \
        >> "$AUDIT_LOG" 2>/dev/null
      exit 0
    fi
    case "$ACTION" in
      BLOCK)
        block_fallback "classifier_${REASON}"
        ;;
      WARN)
        # N1: warn but allow (content already passed regex determinista)
        echo "WARNING [Savia Shield]: ${LABEL} (conf ${CONF}) en $FILE_PATH ($DEST dest, permitido)" >&2
        jq -cn --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")" \
          --arg label "$LABEL" --arg conf "$CONF" --arg file "$FILE_PATH" \
          '{ts:$ts,layer:"fallback",verdict:"WARN",reason:"classifier_warn",label:$label,confidence:$conf,file:$file}' \
          >> "$AUDIT_LOG" 2>/dev/null
        ;;
      ALLOW)
        : # allow
        ;;
      *)
        # vacío o desconocido: el decisor falló o devolvió algo inesperado
        block_fallback "classifier_invalid_action"
        ;;
    esac
  }
fi

exit 0
