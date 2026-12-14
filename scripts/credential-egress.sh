#!/usr/bin/env bash
# credential-egress.sh — SE-353: resolución de credenciales SOLO en el punto de egress.
# set -uo pipefail
#
# Garantiza que el valor real de una credencial NUNCA esté en el contexto del
# modelo. Los scripts usan marcadores opacos (savia:cred:<key>) que este script
# resuelve únicamente en el subproceso hijo que habla con el destino autorizado.
#
# Almacén protegido: ~/.savia/credential-store/keys.json (0600)
# CRIT-001: todo local, sin proveedor cloud.
#
# Modos:
#   store   KEY [-]             → lee el valor por stdin, cifra y almacena (0600).
#                                 El valor por argv se rechaza (visible en ps/historial).
#                                 Los saltos de línea finales se descartan.
#   resolve KEY --dest DEST     → imprime valor real solo si DEST autorizado.
#                                 Sin --dest → REFUSE (fail-closed).
#   run     [--dest DEST] CMD ARG...
#                               → sustituye savia:cred:<key> en args por la ruta
#                                 /dev/fd/N que contiene el valor y ejecuta en
#                                 subproceso (el valor nunca va en argv ni se imprime).
#                                 Destino: --dest o el host único de las URLs
#                                 de los args; ambiguo o ausente → REFUSE.
#                                 Salvaguarda de enrutado, no barrera: el hijo
#                                 recibe el valor y puede imprimirlo.
#   status                      → keys registradas (nunca valores)
#   audit   [DIR]               → detecta credenciales en texto plano
#
# Ref: SE-353 — Sentinel Credential Substitution
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STORE_DIR="${SAVIA_CRED_STORE_DIR:-$HOME/.savia/credential-store}"
KEYS_FILE="$STORE_DIR/keys.json"
AUTH_DESTS="dev.azure.com github.com api.github.com"

_mk_store() { mkdir -p "$STORE_DIR" 2>/dev/null || { echo "ERROR: no se puede crear $STORE_DIR" >&2; exit 1; }; }

# ── Cifrado AES-256-CBC + HMAC-SHA256 (openssl CLI + python3 stdlib) ─────────
# La clave nunca va por argv (visible en /proc/<pid>/cmdline): openssl la lee
# por descriptor (-pass fd:3, PBKDF2) y el HMAC lo calcula python3 leyendo la
# clave por fd 3.
# Formato v2:     v2:ciphertext:mac  — mac = HMAC(clave, "v2|" + ciphertext).
# Formato legado: iv:ciphertext:mac  — -K/-iv raw; solo se lee y se migra a v2.
_derive_key() {
  printf '%s|%s' "$(cat /etc/machine-id 2>/dev/null || hostname)" "$HOME" | sha256sum | cut -d' ' -f1
}

# _hmac KEY DATA → hex. Clave por fd 3, datos por stdin; nada secreto en argv.
_hmac() {
  printf '%s' "$2" | python3 -c 'import hmac,hashlib,os,sys
k=os.fdopen(3,"rb").read()
print(hmac.new(k, sys.stdin.buffer.read(), hashlib.sha256).hexdigest())' 3< <(printf '%s' "$1")
}

_encrypt() {
  local plain="$1" key ciph mac
  key=$(_derive_key)
  ciph=$(printf '%s' "$plain" | openssl enc -aes-256-cbc -pbkdf2 -iter 100000 -salt \
           -pass fd:3 -a -A 3< <(printf '%s' "$key") 2>/dev/null) || return 1
  [[ -n "$ciph" ]] || return 1
  mac=$(_hmac "$key" "v2|$ciph") || return 1
  printf 'v2:%s:%s' "$ciph" "$mac"
}

# _decrypt BLOB → valor (vacío y rc != 0 si el MAC no cuadra).
_decrypt() {
  local blob="$1" iv ciph mac key rest
  key=$(_derive_key)
  if [[ "$blob" == v2:* ]]; then
    rest="${blob#v2:}"; ciph="${rest%%:*}"; mac="${rest#*:}"
    [[ -n "$ciph" && "$(_hmac "$key" "v2|$ciph")" == "$mac" ]] || return 1
    printf '%s' "$ciph" | openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 \
      -pass fd:3 -a -A 3< <(printf '%s' "$key") 2>/dev/null
    return
  fi
  iv="${blob%%:*}"; rest="${blob#*:}"
  ciph="${rest%%:*}"; mac="${rest#*:}"
  [[ "$iv" =~ ^[0-9a-f]{32}$ && "$(_hmac "$key" "$iv|$ciph")" == "$mac" ]] || return 1
  # Única ruta con la clave en argv: openssl no acepta una clave raw por fd.
  # Se recorre una vez por credencial: cmd_resolve la reescribe en v2.
  printf '%s' "$ciph" | openssl enc -d -aes-256-cbc -K "$key" -iv "$iv" -a -A 2>/dev/null
}

# _put_blob KEY BLOB → lectura-modificación-escritura serializada (flock) y
# atómica con 0600. Un keys.json ilegible o con esquema inesperado ABORTA:
# nunca se sustituye por un documento con solo la clave nueva.
_put_blob() {
  python3 - "$STORE_DIR" "$KEYS_FILE" "$1" "$2" <<'PY' || return 1
import json, sys, os, fcntl, tempfile
sd, store, k, b = sys.argv[1:5]
lock = open(os.path.join(sd, '.keys.lock'), 'a')
fcntl.flock(lock, fcntl.LOCK_EX)
d = {}
if os.path.exists(store):
    try:
        d = json.load(open(store))
    except Exception:
        sys.stderr.write("ERROR: almacén ilegible (JSON inválido); no se modifica\n"); sys.exit(3)
    if not isinstance(d, dict):
        sys.stderr.write("ERROR: almacén con esquema inesperado; no se modifica\n"); sys.exit(3)
d[k] = b
fd, tmp = tempfile.mkstemp(dir=sd, prefix='.keys.')
try:
    with os.fdopen(fd, 'w') as f:
        json.dump(d, f, indent=2)
    os.chmod(tmp, 0o600)
    os.replace(tmp, store)
except Exception:
    try: os.unlink(tmp)
    except OSError: pass
    sys.exit(1)
PY
}

# ── store: cifrar y persistir (atómico + 0600) ───────────────────────────────
cmd_store() {
  local key="${1:-}" src="${2:--}"
  [[ -z "$key" ]] && { echo "Uso: printf '%s' \"\$SECRETO\" | credential-egress.sh store KEY [-]" >&2; exit 1; }
  if [[ "$src" != "-" || $# -gt 2 ]]; then
    # El valor por argv queda en ps y en el historial del shell: no se acepta.
    echo "ERROR: 'store KEY VALUE' eliminado: el secreto por argv es visible en ps/historial." >&2
    echo "Uso: printf '%s' \"\$SECRETO\" | credential-egress.sh store KEY [-]" >&2
    exit 1
  fi
  local value
  value=$(cat)
  [[ -z "$value" ]] && { echo "ERROR: valor vacío en stdin. Nada almacenado." >&2; exit 1; }
  _mk_store
  local blob
  blob=$(_encrypt "$value") || { echo "ERROR: cifrado falló. Nada almacenado." >&2; exit 1; }
  _put_blob "$key" "$blob" || { echo "ERROR: escritura falló" >&2; exit 1; }
  echo "✓ Credencial almacenada cifrada: $key"
}

# ── destino: coincidencia exacta con la allowlist (sin regex, sin subcadenas) ──
# Los nombres de host no distinguen mayúsculas: se compara en minúsculas.
_dest_authorized() {
  local dest="${1,,}" d
  [[ -n "$dest" ]] || return 1
  for d in $AUTH_DESTS; do [[ "$dest" == "$d" ]] && return 0; done
  return 1
}

# Hosts de todas las URLs (scheme://[user@]host[:port]) que aparezcan en un
# argumento, en cualquier posición: '--url=https://x', scripts de 'bash -c', etc.
# Imprime un host por línea. Devuelve 2 si alguna autoridad es ambigua
# ('\', '%', vacía o con caracteres fuera de [a-z0-9.-]): los parsers difieren
# en cómo la interpretan (p. ej. 'https://evil\@github.com').
_URL_RE='[A-Za-z][A-Za-z0-9+.-]*://([^]/?#[:space:]"'"'"'`;|&<>()[]*)'
_arg_hosts() {
  local rest="$1" auth h bad=0
  while [[ "$rest" =~ $_URL_RE ]]; do
    auth="${BASH_REMATCH[1]}"
    rest="${rest#*"${BASH_REMATCH[0]}"}"
    if [[ "$auth" == *[\\%]* ]]; then bad=1; continue; fi
    h="${auth##*@}"; h="${h%%:*}"; h="${h,,}"
    if [[ -z "$h" || ! "$h" =~ ^[a-z0-9.-]+$ ]]; then bad=1; continue; fi
    printf '%s\n' "$h"
  done
  return $(( bad ? 2 : 0 ))
}

# ── resolve: valor real solo para destino autorizado ─────────────────────────
cmd_resolve() {
  local key="${1:-}" dest=""
  shift 2>/dev/null || true
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dest) [[ $# -ge 2 ]] || { echo "ERROR: --dest sin valor. REFUSE." >&2; exit 1; }
              dest="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  [[ -z "$key" ]] && { echo "Uso: credential-egress.sh resolve KEY --dest DEST" >&2; exit 1; }

  # AC-2: fail-closed — sin destino o destino no autorizado → REFUSE
  if [[ -z "$dest" ]]; then
    echo "ERROR: falta --dest. REFUSE (fail-closed)." >&2
    exit 1
  fi
  if ! _dest_authorized "$dest"; then
    echo "ERROR: destino '$dest' no autorizado. REFUSE." >&2
    exit 1
  fi
  # La política de egreso (aislado, lista vacía, política ausente) se aplica
  # ANTES de resolver: denegado → ni se descifra ni se entrega descriptor.
  if ! bash "$SCRIPT_DIR/egress-gate.sh" check "${dest,,}" https >/dev/null 2>&1; then
    echo "ERROR: política de egreso deniega '$dest'. REFUSE." >&2
    exit 1
  fi
  [[ -f "$KEYS_FILE" ]] || { echo "ERROR: store no existe ($KEYS_FILE)" >&2; exit 1; }

  local blob
  blob=$(python3 - "$KEYS_FILE" "$key" <<'PY'
import json, sys
try: d = json.load(open(sys.argv[1]))
except Exception:
    sys.stderr.write("ERROR: almacén ilegible\n"); sys.exit(3)
if not isinstance(d, dict):
    sys.stderr.write("ERROR: almacén con esquema inesperado\n"); sys.exit(3)
v = d.get(sys.argv[2], '')
print(v if isinstance(v, str) else '')
PY
) || { echo "ERROR: no se pudo leer el almacén. REFUSE." >&2; exit 1; }
  [[ -z "$blob" ]] && { echo "ERROR: marcador '$key' no registrado. REFUSE." >&2; exit 1; }

  local real
  real=$(_decrypt "$blob") || real=""
  [[ -z "$real" ]] && { echo "ERROR: descifrado falló (¿cambió machine-id?). REFUSE." >&2; exit 1; }
  if [[ "$blob" != v2:* ]]; then
    local nb
    if nb=$(_encrypt "$real") && _put_blob "$key" "$nb"; then
      echo "AVISO: '$key' migrada al formato v2 (clave fuera de argv)." >&2
    else
      echo "AVISO: no se pudo migrar '$key' a v2; sigue en formato legado." >&2
    fi
  fi
  printf '%s\n' "$real"
}

# ── run: sustituye savia:cred:<key> en args y ejecuta en hijo ────────────────
cmd_run() {
  local dest="" arg h
  if [[ "${1:-}" == "--dest" ]]; then
    [[ $# -ge 2 ]] || { echo "ERROR: --dest sin valor. REFUSE." >&2; exit 1; }
    dest="$2"; shift 2
  fi
  [[ $# -eq 0 ]] && { echo "Uso: credential-egress.sh run [--dest DEST] CMD ARG..." >&2; exit 1; }
  # Sin marcadores no hay credencial que proteger: se ejecuta tal cual.
  local has_marker=0
  for arg in "$@"; do [[ "$arg" == savia:cred:* ]] && has_marker=1; done
  if [[ $has_marker -eq 0 ]]; then "$@"; return; fi
  # Salvaguarda de ENRUTADO, no barrera frente a un llamante hostil: todas las
  # URLs que aparezcan en los args (también dentro de '--url=...' o de un
  # script de 'bash -c') deben ser de un único host y coincidir con --dest.
  # Evita mandar la credencial por error a otro host escrito como URL. NO
  # impide que el comando la imprima por stdout ni que la envíe a un host que
  # no aparezca como 'esquema://host' (variables, ficheros, 'curl host').
  # Ver «Límites» en docs/rules/domain/secret-redaction-policy.md.
  local -a hosts=()
  local hs rc
  for arg in "$@"; do
    hs=$(_arg_hosts "$arg"); rc=$?
    if [[ $rc -ne 0 ]]; then
      echo "ERROR: URL con autoridad ambigua en los args. REFUSE." >&2; exit 1
    fi
    while IFS= read -r h; do
      [[ -n "$h" ]] || continue
      [[ " ${hosts[*]} " == *" $h "* ]] || hosts+=("$h")
    done <<<"$hs"
  done
  if [[ ${#hosts[@]} -gt 1 ]]; then
    echo "ERROR: varios destinos en los args (${hosts[*]}). REFUSE." >&2; exit 1
  fi
  if [[ ${#hosts[@]} -eq 1 ]]; then
    if [[ -n "$dest" && "${dest,,}" != "${hosts[0]}" ]]; then
      echo "ERROR: --dest '$dest' no coincide con el host '${hosts[0]}' de los args. REFUSE." >&2; exit 1
    fi
    dest="${hosts[0]}"
  fi
  # El valor nunca va al argv del hijo (visible en /proc/<pid>/cmdline y ps):
  # cada marcador se sustituye por la ruta /dev/fd/N de una tubería que solo
  # contiene el valor (sin salto de línea final). printf es builtin, así que
  # tampoco aparece en el argv de ningún proceso. La tubería se lee una vez.
  local -a args=()
  local fd
  for arg in "$@"; do
    if [[ "$arg" == savia:cred:* ]]; then
      local key="${arg#savia:cred:}"
      local real
      real=$(cmd_resolve "$key" --dest "$dest") || exit 1
      exec {fd}< <(printf '%s' "$real")
      unset real
      args+=("/dev/fd/$fd")
    else
      args+=("$arg")
    fi
  done
  "${args[@]}"
}

# ── status: lista keys sin valores ────────────────────────────────────────────
cmd_status() {
  [[ -f "$KEYS_FILE" ]] || { echo "Store vacía: $KEYS_FILE"; return 0; }
  echo "Marcadores registrados (sin valores):"
  python3 - "$KEYS_FILE" <<'PY' || { echo "ERROR: almacén ilegible" >&2; return 1; }
import json, sys
try: d = json.load(open(sys.argv[1]))
except Exception: sys.exit(3)
if not isinstance(d, dict): sys.exit(3)
for k in d: print(f"  - {k}")
PY
}

# ── audit: detecta credenciales en texto plano ────────────────────────────────
cmd_audit() {
  local root="${1:-$PWD}"
  [[ -d "$root" ]] || { echo "ERROR: la raíz '$root' no existe o no es un directorio" >&2; return 1; }
  local -a dirs=()
  local d
  for d in scripts .claude; do [[ -d "$root/$d" ]] && dirs+=("$root/$d"); done
  [[ ${#dirs[@]} -gt 0 ]] || { echo "ERROR: '$root' no contiene scripts/ ni .claude/" >&2; return 1; }
  echo "Audit de credenciales en texto plano (solo fichero:línea:categoría, nunca el valor):"
  _audit_scan 'ghp_[A-Za-z0-9]{20,}|gho_|PAT *= *[A-Za-z0-9]{40,}' \
    '\.git/|node_modules|/tests/|pat_file|PAT_FILE|_PAT_FILE|\$PAT' \
    "credencial en texto plano" "${dirs[@]}" || return 1
  echo "Interpolaciones directas de cat PAT_FILE (candidatas a migración):"
  _audit_scan 'cat \$PAT_FILE|\$\(cat \$PAT_FILE' "" \
    "interpolación de PAT_FILE" "$root/scripts" || return 1
}

# _audit_scan PATRÓN EXCLUSIÓN CATEGORÍA DIR... → imprime fichero:línea: categoría.
# El contenido de la línea NO sale nunca. rc de grep > 1 (error de lectura) falla;
# rc 1 (sin coincidencias) no. Se cuentan TODOS los hallazgos; se muestran 10.
_audit_scan() {
  local pat="$1" excl="$2" cat="$3"; shift 3
  [[ -d "${1:-}" ]] || return 0
  local tmp rc n
  tmp=$(mktemp) || return 1
  grep -rnIE -e "$pat" "$@" > "$tmp" 2>/dev/null; rc=$?
  if [[ $rc -gt 1 ]]; then
    echo "ERROR: fallo de lectura durante el audit" >&2
    command rm -f "$tmp"
    return 1
  fi
  if [[ -n "$excl" ]]; then
    grep -vE -e "$excl" "$tmp" > "$tmp.f" 2>/dev/null
    command mv "$tmp.f" "$tmp"
  fi
  n=$(wc -l < "$tmp")
  awk -F: -v c="$cat" 'NR<=10 { print $1 ":" $2 ": " c }' "$tmp"
  if [[ $n -gt 10 ]]; then echo "  $n hallazgos en total (se muestran 10)"
  elif [[ $n -gt 0 ]]; then echo "  $n hallazgos"; fi
  command rm -f "$tmp"
  return 0
}

case "${1:-help}" in
  store)  shift; cmd_store "$@" ;;
  resolve) shift; cmd_resolve "$@" ;;
  run)    shift; cmd_run "$@" ;;
  status) cmd_status ;;
  audit)  cmd_audit "${2:-$PWD}" ;;
  help|*) cat <<'USAGE'
credential-egress.sh {store|resolve|run|status|audit}

  store KEY [-]            → lee el valor por stdin, cifra y almacena en
                             ~/.savia/credential-store/keys.json
                             (printf '%s' "$SECRETO" | credential-egress.sh store KEY)
  resolve KEY --dest D     → imprime valor real; sin --dest o D no autorizado → REFUSE
  run [--dest D] CMD ARG... → sustituye savia:cred:<key> por /dev/fd/N (el valor,
                             leído una vez) y ejecuta en hijo;
                             destino = --dest o host único de las URLs de los args.
                             Salvaguarda de enrutado: el hijo recibe el valor y
                             puede imprimirlo (ver secret-redaction-policy.md)
  status                   → lista marcadores registrados (nunca valores)
  audit [DIR]              → detecta credenciales en texto plano / cat $PAT_FILE
USAGE
    exit 0 ;;
esac
