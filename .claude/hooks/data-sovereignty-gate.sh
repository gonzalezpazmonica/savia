#!/usr/bin/env bash
# data-sovereignty-gate.sh — Savia Shield unified gate hook (-e omitted: grep returns 1)
# Profile tier: security
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
# Binarios solo de directorios del sistema no escribibles: un jq plantado en ~/.local/bin que salía 0
# sin imprimir nada desactivaba el gate. Sin la librería no se puede garantizar: fallo cerrado.
# shellcheck source=/dev/null
source "$LIB_DIR/safe-env.sh" 2>/dev/null || { echo "BLOQUEADO [Savia Shield]: falta lib/safe-env.sh; no se puede evaluar." >&2; exit 2; }
savia_safe_path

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
  if command -v timeout >/dev/null 2>&1 && timeout --version >/dev/null 2>&1; then
    INPUT=$(timeout 3 cat 2>/dev/null) || true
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
  local p="$1" abs dir err
  case "$p" in /*) abs="$p" ;; *) abs="$PWD/$p" ;; esac
  dir=$(dirname "$abs")
  while [[ ! -d "$dir" && "$dir" != "/" ]]; do dir=$(dirname "$dir"); done
  command -v git >/dev/null 2>&1 || return 1
  if ! err=$(_dsg_git -C "$dir" rev-parse --show-toplevel 2>&1 >/dev/null); then
    [[ "$err" == *"not a git repository"* ]]
    return
  fi
  _dsg_git -C "$dir" check-ignore -q -- "$abs" 2>/dev/null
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
# El daemon no autentica a quien responde en su puerto, recorta el contenido y exime projects/ por
# nombre. Por eso su permiso (o sus rebajas SH01 y N3/N4) no termina aquí: las comprobaciones
# deterministas de secretos de abajo se aplican siempre; solo el clasificador se omite, porque el
# daemon ya clasifica. Su BLOCK sí es definitivo.
DAEMON_DECIDED=false
if curl -sf --max-time 2 "$SHIELD_URL/health" >/dev/null 2>&1; then
  RESULT=$(curl -s --max-time 10 \
    -X POST "$SHIELD_URL/gate" \
    -H "Content-Type: application/json" \
    $TOKEN_HEADER \
    -d "$INPUT" 2>/dev/null)

  if [[ -n "$RESULT" ]]; then
    if echo "$RESULT" | grep -q '"BLOCK"'; then
      # SPEC-SH01: code-pattern allowlist override
      # If BLOCK was caused only by code-like tokens (kwargs, method names,
      # framework types) in a script file, downgrade to WARN.
      SH01_ALLOW=false
      case "$NORM_PATH" in
        *.py|*.sh|*.ps1|*.js|*.mjs|*.ts|*.tsx|*.tool|*/scripts/*|*/hooks/*|*/tools/*|*/tests/*)
          ENT_TEXTS=$(echo "$RESULT" | jq -r '.entities[]?.text // empty' 2>/dev/null)
          # SH01 (SE-453 S27): nombre de organizacion con forma de namespace
          # (Amazon.com, Microsoft.Com, Acme.org): mayuscula inicial + sufijo TLD.
          # Nunca cuenta como codigo, ni con prefijo permitido. Excepcion: los
          # namespaces reales System.*.IO / System.*.Net y Microsoft|Azure.*.AI / .App
          # (ultimo segmento exacto, con esa capitalizacion).
          ORG_TLD=$(echo "$ENT_TEXTS" \
            | grep -E '^[A-Z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+)*\.[A-Za-z]+$' \
            | grep -iE '\.(com|org|net|io|co|es|eu|ai|dev|app|info|biz|edu|gov)$' \
            | grep -vE '^System(\.[A-Za-z_][A-Za-z0-9_-]*)*\.(IO|Net)$' \
            | grep -vE '^(Microsoft|Azure)(\.[A-Za-z_][A-Za-z0-9_-]*)*\.(AI|App)$')
          if [[ -n "$ENT_TEXTS" && -z "$ORG_TLD" ]]; then
            # SH01 allowlist: match if entity text looks like code (kwargs, module paths, type names)
            NON_CODE=$(echo "$ENT_TEXTS" | grep -viE '(^timeout=[A-Za-z0-9_.]+$|^urllib(\.[A-Za-z_][A-Za-z0-9_]*)+$|^websockets?(\.[A-Za-z_][A-Za-z0-9_]*)*$|^Exception$|^BaseException$|^[A-Z][a-zA-Z]*Error$|^[A-Z][a-zA-Z]*Exception$|^(class|def|import|from|async|await) [A-Za-z_][A-Za-z0-9_.]*$|^\*{0,2}kwargs$|^Start-Process$|^Get-Process$|^Stop-Process$|^suppress_origin$|^iso8601$|^(return|throw|catch) [A-Za-z_][A-Za-z0-9_.]*$|^(Microsoft|System|Azure|Google|Amazon)(\.[A-Za-z_][A-Za-z0-9_-]*)+(<[A-Za-z, ]+>|\(\))?$|^Origin$|^CSRF$|^JSON$|^XML$|^HTTPS?$|^REST$|^API$|^SDK$|^args$|^argv$|^stdin$|^stdout$|^stderr$|^(datetime|timedelta)(\.[A-Za-z_]+(\(\))?|\([^ ]*)?$|^Path$|^[A-Za-z_][A-Za-z0-9_.]*=([0-9]+|True|False|None)$|^True$|^False$|^None$|^self$|^cls$|^today$|^days$|^offset$|^localhost$|^127(\.[0-9]+){3}$|^0\.0\.0\.0$|^((localhost|127(\.[0-9]+){3}|0\.0\.0\.0):|:|port=)?(8080|8443|9222|9223)$|^Dedup$|^Dedupe$|^HTTPServer$|^APIRouter$|^RESTful$|^ChromeDriver$|^github\.com$|^websockets?-client$|^Hierarchy-(Forward|Reverse)$|^YYYY(-MM(-DD)?)?$|^MM-DD$|^webSocket$|^createTarget$|^devtools$|^(Chrome|Chromium|DevTools|Playwright|Selenium|firefox|safari)$|^git$|^github$|^repo$|^branch$|^commit$|^push$|^pull$|^merge$|^rebase$|^fetch$|^clone$|^linter$|^TDD$|^BATS$|^pytest$|^jest$|^mocha$|^shellcheck$|^ast$|^regex$|^tokenize$|^serialize$|^deserialize$|^encode$|^decode$|^parse$|^render$|^template$|^format$|^string$|^number$|^boolean$|^object$|^array$|^function$|^method$|^variable$|^constant$|^parameter$|^argument$|^keyword$|^lambda$|^generator$|^iterator$|^decorator$|^annotation$|^interface$|^abstract$|^concrete$|^implementation$|^inheritance$|^polymorphism$|^encapsulation$|^Errores$|^iso8601$|^(HTTPError|URLError|TimeoutError|SyntaxError|TypeError|ValueError|KeyError|NameError|ImportError|ModuleNotFoundError|FileNotFoundError|PermissionError|ConnectionError|RuntimeError|NotImplementedError|OSError|IOError|AttributeError|IndexError|UnicodeError|DeprecationWarning|SyntaxWarning|UserWarning|ResourceWarning|PendingDeprecationWarning|FutureWarning|RuntimeWarning)$|^Source$|^Detected$|^Tier$|^SPEC-[A-Z]+[0-9]*$|^H:%M$|^M:%S$|^Y-%m$|^%Y-%m-%d$|^SessionStart$|^(VSTS|Scheduling|TeamProject|WorkItemType|AssignedTo|IterationPath|AreaPath|ChangedDate|Effort|CompletedWork|RemainingWork)$|^Parent$|^Tags$|^Priority$|^Title$|^State$|^[Bb]loqueado$|^pending$|^active$|^closed$|^deferred$|^discarded$|^wdays$|^span$|^iso_str$|^out_dir$|^tenant_label$|^YYYY-MM-DD HH:MM$|^HH:MM$|^Errores$|^iso8601$|^substr$|^\.stem\.[A-Za-z_]+$|^tenant_url$|^drive_id$|^item_id$|^(page|ws)\.[A-Za-z_][A-Za-z0-9_.()]*$|^cdp_url$|^cdp_port$|^cdp_send$|^eval_in_page$|^find_page$|^ws_connect$|^discover_drive$|^list_recordings$|^download_transcript$|^load_json$|^save_json$|^urllib\.parse$|^urllib\.request$|^urlopen$|^(isoformat|fromisoformat|replace)\([^ ]*$|^[A-Z][a-zA-Z]+Url$|^attachments dispatcher$|^attachment dispatcher$|^dispatch digests$|^Idempotency$|^SharePoint$|^\.csv$|^\.xlsx$|^\.pdf$|^\.docx$|^\.pptx$|^\.doc$|^\.xls$|^\.ppt$|^\.md$|^\.sh$|^\.py$|^\.ps1$|^\.json$|^\.yaml$|^\.yml$|^attachments$|^manifest$|^manifests$|^pre-downloaded$|^download_dir$|^manifest_dir$|^digest_type$|^SUPPORTED_EXTS$|^sha256$|^file_hash$|^slugify$|^unsupported$|^dispatched$|^skipped$|^dry-run$|^Counter$|^Counter\([^ ]*$|^OrderedDict$|^defaultdict$|^deque$|^zoneinfo$|^ZoneInfo$|^timezone\.utc$|^utc\)$|^t = tag\.[A-Za-z_]+$|^separators=[^ ]+$|^severity asc$|^id asc$|^priority asc$|^funcionalidad asc$|^excel_id asc$|^rule_code asc$|^incident_id asc$|^WorkItems$|^WorkItem$|^LinkTypes?$|^Hierarchy$|^openpyxl$|^pandas$|^numpy$|^pytest$|^pathlib$|^typing$|^the extension$|^the file$|^a JWT$|^read$|^write$|^close$|^Found$|^Found:$|^Missing$|^canonical$|^alias$|^aliases$|^resolved$|^Mirror$|^# Mirror$|^real_to_canonical$|^applies$|^applied$)' 2>/dev/null)
            if [[ -z "$NON_CODE" ]]; then
              SH01_ALLOW=true
            fi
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
        echo "$RESULT" | jq -r '.entities[]? | "  [\(.type)] \(.text)"' 2>/dev/null | head -5 >&2
        echo "BLOQUEADO [Savia Shield]: PII detectado en fichero publico" >&2
        echo "$RESULT" | jq -c '. + {ts:now|todate,layer:"gate"}' >> "$AUDIT_LOG" 2>/dev/null
        exit 2
      fi
    fi
    # Un ALLOW/WARN del daemon nunca omite el clasificador local: el daemon no se autentica y
    # cualquier proceso en su puerto puede responder ALLOW (P1 fusion8). Solo su BLOCK es definitivo.
  fi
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
  printf '{"ts":"%s","layer":"fallback","verdict":"BLOCKED","reason":"%s","file":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")" "$reason" "$FILE_PATH" \
    >> "$AUDIT_LOG" 2>/dev/null
  exit 2
}

# NFKC normalize content if python3 available (catches fullwidth digits)
NORM_CONTENT="$CONTENT"
if command -v python3 >/dev/null 2>&1; then
  NORM_CONTENT=$(printf '%s' "$CONTENT" | python3 -c "import sys,unicodedata;print(unicodedata.normalize('NFKC',sys.stdin.read()))" 2>/dev/null) || NORM_CONTENT="$CONTENT"
fi

# Cross-write: if file exists, combine existing + new content for split detection
CROSSWRITE_PAT='Server=.*[Pp]assword=|[Pp]assword=.*Server='
if [[ -f "$FILE_PATH" ]]; then
  # Fichero entero: con head -c 10000 la mitad escrita antes de ese punto no se cruzaba.
  EXISTING=$(cat -- "$FILE_PATH" 2>/dev/null) || true
  if [[ -n "$EXISTING" ]]; then
    COMBINED="${EXISTING} ${NORM_CONTENT}"
    if echo "$COMBINED" | grep -qiE "$CROSSWRITE_PAT"; then
      block_fallback "split_write"
    fi
  fi
fi

# Base64 decode check: find long base64 blobs and scan decoded content.
# Todos los bloques (con head -3 un secreto en el cuarto pasaba), en un único proceso: uno por bloque
# llevaba un lockfile grande o un relleno de miles de bloques hasta el timeout del hook (15 s).
B64_RE='[A-Za-z0-9+/]{40,}={0,2}'
B64_SECRET_RE='(jdbc:|mongodb|AKIA[0-9A-Z]{16})'
B64_MAX_LOOP=1000
if command -v python3 >/dev/null 2>&1; then
  B64_VERDICT=$(printf '%s' "$NORM_CONTENT" | python3 -c '
import base64, binascii, re, sys
text = sys.stdin.read()
secret = re.compile(sys.argv[2], re.I)
for blob in set(re.findall(sys.argv[1], text)):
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
' "$B64_RE" "$B64_SECRET_RE" 2>/dev/null) || B64_VERDICT=""
  case "$B64_VERDICT" in
    ok) ;;
    hit) block_fallback "base64_credential" ;;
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
    if echo "$DECODED" | grep -qiE "$B64_SECRET_RE"; then
      block_fallback "base64_credential"
    fi
  done
fi

# Inline regex on normalized content
CRED_CONN='(jdbc:|mongodb[+]srv://)'
if echo "$NORM_CONTENT" | grep -qiE "$CRED_CONN"; then
  block_fallback "connection_string"
elif echo "$NORM_CONTENT" | grep -qiE "$CROSSWRITE_PAT"; then
  block_fallback "connection_string"
elif echo "$NORM_CONTENT" | grep -qE "AKIA[0-9A-Z]{16}"; then
  block_fallback "aws_key"
elif echo "$NORM_CONTENT" | grep -qE '(ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{82,})'; then
  block_fallback "github_token"
elif echo "$NORM_CONTENT" | grep -qE 'sk-(proj-)?[A-Za-z0-9]{32,}'; then
  block_fallback "openai_key"
elif echo "$NORM_CONTENT" | grep -qE 'sv=20[0-9]{2}-'; then
  block_fallback "azure_sas"
elif echo "$NORM_CONTENT" | grep -qiE -- '-----BEGIN.*PRIV[AEIOU]*TE KEY-----'; then
  block_fallback "private_key"
elif echo "$NORM_CONTENT" | grep -qE '(192\.168\.[0-9]+\.[0-9]+|10\.[0-9]+\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+)'; then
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
if [[ ${#NORM_CONTENT} -gt 50 ]]; then
  # Fallo cerrado: sin los dos scripts ejecutables no hay clasificación y no se puede dar por bueno.
  if [[ ! -x "$CLASSIFY" ]] || [[ ! -x "$DECIDE" ]]; then
    block_fallback "classifier_unavailable"
  fi
  # El clasificador lee solo los primeros 20 000 caracteres (su propio tope de contexto); el resto
  # ya lo han recorrido las regex deterministas de arriba.
  CLASS_OUT=$(printf '%s' "${NORM_CONTENT:0:20000}" | "$HOOK_BASH" "$CLASSIFY" --context-path "$NORM_PATH" 2>/dev/null)
  # Fallo cerrado: una salida vacía o que no sea un objeto JSON no es un veredicto.
  if [[ -z "$CLASS_OUT" ]] || ! printf '%s' "$CLASS_OUT" | jq -e 'type == "object"' >/dev/null 2>&1; then
    block_fallback "classifier_malformed_output"
  fi
  {
    DEST="n4"; [[ "$IS_N1_DEST" == "true" ]] && DEST="n1"
    DEC=$(printf '%s' "$CLASS_OUT" | "$HOOK_BASH" "$DECIDE" --dest "$DEST" 2>/dev/null)
    # Sin acción reconocible no hay veredicto: antes `.action // "ALLOW"` lo contaba como permitido.
    ACTION=$(printf '%s' "$DEC" | jq -r 'if type == "object" then (.action // "") else "" end' 2>/dev/null) || ACTION=""
    case "$ACTION" in ALLOW|WARN|BLOCK) ;; *) block_fallback "classifier_malformed_decision" ;; esac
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
      printf '{"ts":"%s","layer":"fallback","verdict":"WARN","reason":"classifier_confidential_protected","dest":"protected","label":"%s","confidence":"%s","file":"%s"}\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")" "$LABEL" "$CONF" "$FILE_PATH" \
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
        printf '{"ts":"%s","layer":"fallback","verdict":"WARN","reason":"classifier_warn","label":"%s","confidence":"%s","file":"%s"}\n' \
          "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")" "$LABEL" "$CONF" "$FILE_PATH" \
          >> "$AUDIT_LOG" 2>/dev/null
        ;;
      ALLOW)
        : # allow
        ;;
      *)
        block_fallback "classifier_malformed_decision"
        ;;
    esac
  }
fi

exit 0
