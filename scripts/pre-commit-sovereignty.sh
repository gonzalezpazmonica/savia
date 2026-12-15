#!/usr/bin/env bash
set -uo pipefail
# NOTE: -e omitted intentionally — grep returns 1 on no-match which would
# abort the script. All error paths are guarded explicitly with || or if/fi.
# pre-commit-sovereignty.sh — Git pre-commit hook
# Scans ALL staged files for sensitive data patterns
# Full file content, no truncation — last line of defense before git

RED='\033[0;31m'; NC='\033[0m'

# Only scan files that are git-tracked (N1 public).
# -z: sin él, git entrecomilla los nombres con caracteres no ASCII ("cl\303\251.ts") y el test -f de abajo
# fallaba en silencio: ese fichero se publicaba sin escanear.
STAGED_Z=$(mktemp 2>/dev/null) || { echo "SAVIA SHIELD: no se pudo crear un temporal; no se puede evaluar." >&2; exit 1; }
SCAN=$(mktemp 2>/dev/null) || { echo "SAVIA SHIELD: no se pudo crear un temporal; no se puede evaluar." >&2; exit 1; }
trap 'rm -f "$STAGED_Z" "$SCAN"' EXIT
git diff --cached --name-only -z --diff-filter=ACM > "$STAGED_Z" 2>/dev/null || { echo "SAVIA SHIELD: git no pudo listar lo staged; no se puede evaluar." >&2; exit 1; }
[[ -s "$STAGED_Z" ]] || exit 0

BLOCKED=0
FINDINGS=""
B64_SECRET_RE='(jdbc:|Server=.*Password=|AKIA|ghp_|sk-)'

while IFS= read -r -d '' file; do
  # Se escanea el blob del índice (lo que se publica), no el árbol de trabajo: un fichero modificado
  # tras el `git add` ocultaba lo staged. Sin poder leer el blob no hay veredicto: bloquea.
  if ! git show ":$file" > "$SCAN" 2>/dev/null; then
    BLOCKED=$((BLOCKED + 1))
    FINDINGS+="  $file (no_se_pudo_leer_el_indice)\n"
    continue
  fi

  # Sin exenciones por ruta: lo que llega al índice se publica con el commit. Antes se saltaban
  # projects/* y otras rutas «privadas», pero en este repo hay más de 1600 ficheros versionados bajo
  # projects/. Lo privado de verdad está en .gitignore y nunca llega al stage.
  # En projects/ (código de producto) una IP interna avisa en vez de bloquear: sus tests y docs usan
  # IPs de LAN como datos de ejemplo. Las credenciales bloquean igual.
  IN_PROJECT=false
  case "$file" in projects/*) IN_PROJECT=true ;; esac

  # Los binarios NO se omiten: un fichero que git trata como binario puede llevar una credencial en
  # claro. Se escanean los bytes del blob (grep -a) y, antes, se descomprimen los contenedores que
  # entiende sovereignty-expand-binary.py (zip/docx/xlsx/pptx/jar, PDF Flate, gzip/bz2/xz). Un
  # contenedor que no se puede inspeccionar (corrupto, cifrado, enorme) bloquea: sin veredicto no se publica.
  if command -v python3 >/dev/null 2>&1; then
    python3 -I "$(dirname "${BASH_SOURCE[0]}")/sovereignty-expand-binary.py" "$SCAN" 2>/dev/null
    EXPAND_RC=$?
  else
    EXPAND_RC=0
    case "$(head -c 2 "$SCAN" 2>/dev/null)" in PK|%P) EXPAND_RC=2 ;; esac
  fi
  if [[ $EXPAND_RC -ne 0 ]]; then
    BLOCKED=$((BLOCKED + 1))
    FINDINGS+="  $file (binario_no_inspeccionable)\n"
    continue
  fi

  # High-confidence credential patterns — FULL file scan
  HIT=""
  if grep -aqiE "(jdbc:|mongodb[+]srv://|Server=.*Password=)" "$SCAN" 2>/dev/null; then
    HIT="connection_string"
  elif grep -aqE "AKIA[0-9A-Z]{16}" "$SCAN" 2>/dev/null; then
    HIT="aws_key"
  elif grep -aqE "(ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{82,})" "$SCAN" 2>/dev/null; then
    HIT="github_token"
  elif grep -aqE "sk-(proj-)?[A-Za-z0-9]{32,}" "$SCAN" 2>/dev/null; then
    HIT="openai_key"
  elif grep -aqiE "sv=20[0-9]{2}-" "$SCAN" 2>/dev/null; then
    HIT="azure_sas"
  elif grep -aqE "AIza[0-9A-Za-z_-]{35}" "$SCAN" 2>/dev/null; then
    HIT="google_api_key"
  elif grep -aqiE -- "-----BEGIN.*PRIVATE KEY-----" "$SCAN" 2>/dev/null; then
    HIT="private_key"
  elif grep -aqE "(192[.]168[.][0-9]+[.][0-9]+|10[.][0-9]+[.][0-9]+[.][0-9]+|172[.](1[6-9]|2[0-9]|3[01])[.][0-9]+[.][0-9]+)" "$SCAN" 2>/dev/null; then
    # Exclude RFC 5737 documentation IPs (used by Savia Shield masking)
    if ! grep -aqE "(192[.]0[.]2[.]|198[.]51[.]100[.]|203[.]0[.]113[.])" "$SCAN" 2>/dev/null; then
      if [[ "$IN_PROJECT" == "true" ]]; then
        echo "SAVIA SHIELD (aviso): IP interna en $file; revisa que sea un dato de ejemplo." >&2
      else
        HIT="internal_ip"
      fi
    fi
  fi

  # Base64 encoded secrets
  if [[ -z "$HIT" ]]; then
    # Todos los bloques, en un único proceso (con head -20 un secreto en el bloque 21 pasaba). Sin python3
    # o si falla, no hay veredicto: bloquea.
    B64_VERDICT=""
    if command -v python3 >/dev/null 2>&1; then
      B64_VERDICT=$(python3 -c '
import base64, binascii, re, sys
text = open(sys.argv[1], encoding="latin-1").read()
secret = re.compile(sys.argv[2], re.I)
for blob in set(re.findall(r"[A-Za-z0-9+/]{40,}={0,2}", text)):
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
' "$SCAN" "$B64_SECRET_RE" 2>/dev/null) || B64_VERDICT=""
    fi
    case "$B64_VERDICT" in
      ok) ;;
      hit) HIT="base64_encoded_secret" ;;
      *) HIT="base64_check_failed" ;;
    esac
  fi

  if [[ -n "$HIT" ]]; then
    BLOCKED=$((BLOCKED + 1))
    FINDINGS+="  $file ($HIT)\n"
  fi
done < "$STAGED_Z"

if [[ $BLOCKED -gt 0 ]]; then
  echo -e "${RED}SAVIA SHIELD: $BLOCKED file(s) contain sensitive data${NC}" >&2
  echo -e "$FINDINGS" >&2
  echo "Remove the data or keep it in a git-ignored local file (config.local/, *.local.*); tracked files under projects/ are public and blocked too." >&2
  echo "To inspect: grep -rn 'pattern' <file>" >&2
  exit 1
fi

exit 0
