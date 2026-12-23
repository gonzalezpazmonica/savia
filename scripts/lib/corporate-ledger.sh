#!/usr/bin/env bash
# corporate-ledger.sh — definición única de la cadena de hashes y del punto de anclaje
# de los ledgers corporativos (adopción y monotonía). Lo cargan el escritor y el verificador
# para que no puedan discrepar (auditoría 2026-12-11, P2-6) y para que un ledger truncado
# o reescrito no verifique (P1-4).
#
# Cadena: prev_ledger_hash de cada registro = sha256 de la línea anterior (con su salto de
# línea); el primero lleva "genesis".
# Anclaje: <ledger>.head = "<nº de registros> <sha256 de la última línea>[ <hmac>]".
#   - LEDGER_CHECKPOINT_DIR: guarda los .head en otro directorio (idealmente fuera del repo
#     y de la zona de escritura de quien aporta tarjetas).
#   - LEDGER_HMAC_KEY_FILE: si existe, el anclaje lleva HMAC-SHA256 con esa clave y el
#     verificador lo exige; sin clave, el anclaje detecta truncado y reescritura accidentales
#     pero no a quien pueda reescribir también el .head.

cl_last_line_hash() {  # cl_last_line_hash <ledger>
  tail -n 1 "$1" | sha256sum | awk '{print $1}'
}

cl_prev_hash() {  # cl_prev_hash <ledger>: valor para prev_ledger_hash del próximo registro
  if [[ -f "$1" && -s "$1" ]]; then
    cl_last_line_hash "$1"
  else
    echo "genesis"
  fi
}

cl_checkpoint_path() {  # cl_checkpoint_path <ledger>
  if [[ -n "${LEDGER_CHECKPOINT_DIR:-}" ]]; then
    echo "$LEDGER_CHECKPOINT_DIR/$(basename "$1").head"
  else
    echo "$1.head"
  fi
}

cl_anchor_count() {  # cl_anchor_count <ledger>: nº de registros que declara el anclaje (0 si no hay anclaje; 1 si es ilegible)
  local cp n
  cp=$(cl_checkpoint_path "$1")
  [[ -f "$cp" ]] || { echo 0; return 0; }
  n=$(head -n 1 "$cp" | cut -d' ' -f1)
  # Anclaje presente pero ilegible: fail-closed (cuenta como «hay registros»).
  [[ "$n" =~ ^[0-9]+$ ]] && echo "$n" || echo 1
}

cl_hmac() {  # cl_hmac <mensaje>: HMAC-SHA256 con la clave de LEDGER_HMAC_KEY_FILE
  python3 -c '
import hashlib, hmac, sys
key = open(sys.argv[1], "rb").read()
print(hmac.new(key, sys.argv[2].encode(), hashlib.sha256).hexdigest())
' "$LEDGER_HMAC_KEY_FILE" "$1"
}

cl_checkpoint_body() {  # cl_checkpoint_body <ledger>: "<n> <hash>[ <hmac>]"
  local ledger="$1" count last body
  count=$(wc -l < "$ledger" | tr -d ' ')
  last=$(cl_last_line_hash "$ledger")
  body="$count $last"
  if [[ -n "${LEDGER_HMAC_KEY_FILE:-}" ]]; then
    body="$body $(cl_hmac "$count $last")" || return 1
  fi
  echo "$body"
}

cl_update_checkpoint() {  # cl_update_checkpoint <ledger>: tras cada registro añadido
  local ledger="$1" cp body tmp
  cp=$(cl_checkpoint_path "$ledger")
  body=$(cl_checkpoint_body "$ledger") || return 1
  mkdir -p "$(dirname "$cp")" || return 1
  tmp=$(mktemp "$cp.XXXXXX") || return 1
  printf '%s\n' "$body" > "$tmp" && mv -f "$tmp" "$cp"
}

# cl_verify_checkpoint <ledger>: 0 si el anclaje coincide con el ledger; imprime el motivo si no.
cl_verify_checkpoint() {
  local ledger="$1" cp expected stored
  cp=$(cl_checkpoint_path "$ledger")
  if [[ ! -f "$cp" ]]; then
    echo "NO ANCHOR — falta el punto de anclaje $cp; un ledger sin anclaje no se puede dar por íntegro"
    return 1
  fi
  expected=$(cl_checkpoint_body "$ledger") || { echo "ANCHOR ERROR — no se pudo calcular el anclaje (¿clave ilegible?)"; return 1; }
  stored=$(head -n 1 "$cp")
  if [[ "$stored" != "$expected" ]]; then
    echo "ANCHOR MISMATCH — el ledger no coincide con su anclaje (truncado, reescrito o anclaje sin la clave)"
    return 1
  fi
  return 0
}

# cl_assert_regular <ruta>: falla si la ruta es un symlink o existe y no es fichero regular
# (rutas del ledger y del anclaje configurables: no se escribe a través de enlaces; aud14).
cl_assert_regular() {
  local f="$1"
  if [[ -L "$f" ]]; then
    echo "ERROR: $f es un symlink; se rechaza escribir a través de enlaces." >&2
    return 1
  fi
  if [[ -e "$f" && ! -f "$f" ]]; then
    echo "ERROR: $f no es un fichero regular." >&2
    return 1
  fi
  return 0
}

# cl_locked_append <ledger> <función>: ejecuta <función> <ledger> con exclusión mutua.
# La función lee prev_hash, añade el registro y actualiza el anclaje dentro del lock, de modo
# que dos procesos no pueden enlazar con el mismo registro anterior (aud14 P1).
cl_locked_append() {
  local ledger="$1" fn="$2" lock cp
  command -v flock >/dev/null 2>&1 || { echo "ERROR: flock no disponible; no se puede serializar el ledger." >&2; return 1; }
  mkdir -p "$(dirname "$ledger")" || return 1
  cp=$(cl_checkpoint_path "$ledger")
  lock="$ledger.lock"
  cl_assert_regular "$ledger" && cl_assert_regular "$cp" && cl_assert_regular "$lock" || return 1
  (
    flock -x 9 || exit 1
    "$fn" "$ledger"
  ) 9>>"$lock"
}
