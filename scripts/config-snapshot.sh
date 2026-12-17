#!/usr/bin/env bash
set -uo pipefail
# config-snapshot.sh — SE-405 Slice 2: copias previas de ficheros de configuración.
#
#   snapshot <file>              copia el contenido actual
#   list [<file>]                lista snapshots (id, fecha, tamaño), más reciente primero
#   restore <id> --confirm       restaura; antes guarda snapshot del estado sustituido
#   baseline <file>...           registra el hash vigente como estado de confianza
#   verify <file>...             exit 1 si falta baseline o el hash difiere (fail-closed)
#
# Destino: ${SAVIA_CONFIG_SNAPSHOT_DIR:-$HOME/.savia/config-snapshots}/<basename>/<UTC>-<sha8>
# Un id es "<basename>/<UTC>-<sha8>". Retención: 30 por fichero. La ruta original
# se guarda en "<id>.path" para poder restaurar.
# Ref: docs/specs/SE-405-harness-observability-increments.spec.md

DIR="${SAVIA_CONFIG_SNAPSHOT_DIR:-$HOME/.savia/config-snapshots}"
KEEP="${SAVIA_CONFIG_SNAPSHOT_KEEP:-30}"

# Almacén privado (0700), sin seguir enlaces simbólicos (aud14 P2).
umask 077
safe_dir() {
  local d="$1"
  [[ -L "$d" ]] && { echo "ERROR: enlace simbólico en el almacén: $d" >&2; return 1; }
  mkdir -p -m 700 "$d" 2>/dev/null || [[ -d "$d" ]] || return 1
  [[ -L "$d" || ! -O "$d" ]] && { echo "ERROR: almacén no es propio o es un enlace: $d" >&2; return 1; }
  chmod 700 "$d" || return 1
}
# Escritura atómica: temporal exclusivo (mktemp, O_EXCL) + mv -T; rename no sigue el destino.
atomic_install() { # <src-temp> <dest>
  [[ -L "$2" ]] && { unlink "$2"; }
  mv -fT "$1" "$2"
}

usage() { echo "Usage: $0 {snapshot <file> | list [<file>] | restore <id> --confirm}" >&2; exit 2; }

do_snapshot() {
  local file="${1:-}"
  [[ -f "$file" ]] || { echo "ERROR: no existe: $file" >&2; return 1; }
  local abs; abs=$(cd "$(dirname "$file")" && pwd)/$(basename "$file")
  local base; base=$(basename "$abs")
  local sha; sha=$(sha256sum "$abs" | cut -c1-8)
  local ts; ts=$(date -u +%Y%m%dT%H%M%S%N | cut -c1-21)
  safe_dir "$DIR" && safe_dir "$DIR/$base" || return 1
  local tmp tmpp
  tmp=$(mktemp "$DIR/$base/.tmp.XXXXXX") || return 1
  tmpp=$(mktemp "$DIR/$base/.tmp.XXXXXX") || { unlink "$tmp"; return 1; }
  cp -p "$abs" "$tmp" && printf '%s\n' "$abs" > "$tmpp" || { unlink "$tmp"; unlink "$tmpp"; return 1; }
  atomic_install "$tmp" "$DIR/$base/$ts-$sha" && atomic_install "$tmpp" "$DIR/$base/$ts-$sha.path" || return 1
  # Retención: conservar los KEEP más recientes (los nombres ordenan por fecha).
  local old
  old=$(find "$DIR/$base" -maxdepth 1 -type f ! -name '*.path' -printf '%f\n' | sort -r | tail -n +$((KEEP + 1)))
  local f
  for f in $old; do
    find "$DIR/$base" -maxdepth 1 \( -name "$f" -o -name "$f.path" \) -delete
  done
  echo "$base/$ts-$sha"
}

do_list() {
  local filter=""
  [[ -n "${1:-}" ]] && filter=$(basename "$1")
  [[ -d "$DIR" ]] || return 0
  find "$DIR" -mindepth 2 -maxdepth 2 -type f ! -name '*.path' -printf '%P\t%s\n' \
    | { [[ -n "$filter" ]] && grep "^$filter/" || cat; } | sort -r \
    | awk -F'\t' '{print $1"\t"$2" bytes"}'
}

do_restore() {
  local id="${1:-}" confirm="${2:-}"
  [[ -z "$id" ]] && usage
  [[ "$confirm" == "--confirm" ]] || { echo "ERROR: restore exige --confirm (sin cambios)" >&2; return 2; }
  local snap="$DIR/$id"
  [[ ! -L "$snap" && ! -L "$snap.path" && -f "$snap" && -f "$snap.path" ]] || { echo "ERROR: snapshot desconocido: $id" >&2; return 1; }
  local target; target=$(cat "$snap.path")
  [[ -f "$target" ]] && do_snapshot "$target" >/dev/null
  local tmp; tmp=$(mktemp "$(dirname "$target")/.restore.XXXXXX") || return 1
  cp -p "$snap" "$tmp" && mv -fT "$tmp" "$target" || { unlink "$tmp" 2>/dev/null; return 1; }
  echo "Restaurado $target desde $id"
}

# Baseline de integridad (aud14 P1): detecta cambios hechos fuera de Edit|Write.
baseline_file() { # <abs> -> ruta del registro
  printf '%s/baseline/%s' "$DIR" "$(printf '%s' "$1" | sha256sum | cut -c1-32)"
}
abs_of() { printf '%s/%s' "$(cd "$(dirname "$1")" && pwd)" "$(basename "$1")"; }

do_baseline() {
  [[ $# -gt 0 ]] || usage
  safe_dir "$DIR" && safe_dir "$DIR/baseline" || return 1
  local f abs bf tmp
  for f in "$@"; do
    [[ -f "$f" ]] || { echo "ERROR: no existe: $f" >&2; return 1; }
    abs=$(abs_of "$f"); bf=$(baseline_file "$abs")
    tmp=$(mktemp "$DIR/baseline/.tmp.XXXXXX") || return 1
    printf '%s  %s\n' "$(sha256sum "$abs" | cut -d' ' -f1)" "$abs" > "$tmp" && atomic_install "$tmp" "$bf" || return 1
  done
}

do_verify() {
  [[ $# -gt 0 ]] || usage
  local f abs bf rc=0 want have
  for f in "$@"; do
    [[ -f "$f" ]] || { echo "CAMBIO: $f ya no existe" >&2; rc=1; continue; }
    abs=$(abs_of "$f"); bf=$(baseline_file "$abs")
    if [[ -L "$bf" || ! -f "$bf" ]]; then echo "CAMBIO: sin baseline de confianza para $abs" >&2; rc=1; continue; fi
    want=$(cut -d' ' -f1 "$bf"); have=$(sha256sum "$abs" | cut -d' ' -f1)
    [[ "$want" == "$have" ]] || { echo "CAMBIO: $abs difiere del baseline (${want:0:8} -> ${have:0:8})" >&2; rc=1; }
  done
  return $rc
}

case "${1:-}" in
  baseline) shift; do_baseline "$@" ;;
  verify) shift; do_verify "$@" ;;
  snapshot) shift; do_snapshot "$@" ;;
  list) shift; do_list "$@" ;;
  restore) shift; do_restore "$@" ;;
  *) usage ;;
esac
