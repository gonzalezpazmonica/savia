#!/usr/bin/env bash
set -uo pipefail
# config-snapshot.sh — SE-405 Slice 2: copias previas de ficheros de configuración.
#
#   snapshot <file>              copia el contenido actual
#   list [<file>]                lista snapshots (id, fecha, tamaño), más reciente primero
#   restore <id> --confirm       restaura; antes guarda snapshot del estado sustituido.
#                                Solo dentro del proyecto actual (CLAUDE_PROJECT_DIR, raíz
#                                git o directorio actual) o en las vigiladas de $HOME.
#
# Destino: ${SAVIA_CONFIG_SNAPSHOT_DIR:-$HOME/.savia/config-snapshots}/<basename>/<UTC>-<sha8>
# Un id es "<basename>/<UTC>-<sha8>". Retención: 30 por fichero. La ruta original
# se guarda en "<id>.path" para poder restaurar.
# Ref: docs/specs/SE-405-harness-observability-increments.spec.md

DIR="${SAVIA_CONFIG_SNAPSHOT_DIR:-$HOME/.savia/config-snapshots}"
KEEP="${SAVIA_CONFIG_SNAPSHOT_KEEP:-30}"

usage() { echo "Usage: $0 {snapshot <file> | list [<file>] | restore <id> --confirm}" >&2; exit 2; }

do_snapshot() {
  local file="${1:-}"
  [[ -f "$file" ]] || { echo "ERROR: no existe: $file" >&2; return 1; }
  local abs; abs=$(cd "$(dirname "$file")" && pwd)/$(basename "$file")
  local base; base=$(basename "$abs")
  local sha; sha=$(sha256sum "$abs" | cut -c1-8)
  local ts; ts=$(date -u +%Y%m%dT%H%M%S%N | cut -c1-21)
  mkdir -p "$DIR/$base" || return 1
  cp -p "$abs" "$DIR/$base/$ts-$sha" || return 1
  printf '%s\n' "$abs" > "$DIR/$base/$ts-$sha.path" || return 1
  # Retención: conservar los KEEP más recientes (los nombres ordenan por fecha).
  # La copia que se está restaurando (segundo argumento) no se poda en esta vuelta.
  local old
  old=$(find "$DIR/$base" -maxdepth 1 -type f ! -name '*.path' -printf '%f\n' | sort -r | tail -n +$((KEEP + 1)))
  local f
  for f in $old; do
    [[ "$DIR/$base/$f" != "${2:-}" ]] || continue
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

# Proyecto actual: CLAUDE_PROJECT_DIR, si no la raíz git, si no el directorio
# actual. Vacío si es /, $HOME o un antecesor suyo: abriría los demás proyectos.
project_root() {
  local root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
  root=$(realpath -e -- "$root" 2>/dev/null) || return 0
  local home; home=$(realpath -m -- "$HOME")
  [[ "$root" == / || "$home/" == "$root"/* ]] && return 0
  printf '%s' "$root"
}

do_restore() {
  local id="${1:-}" confirm="${2:-}"
  [[ -z "$id" ]] && usage
  [[ "$confirm" == "--confirm" ]] || { echo "ERROR: restore exige --confirm (sin cambios)" >&2; return 2; }
  # El id es el generado: <basename>/<UTC>-<sha8>, dos segmentos sin '..'.
  if [[ ! "$id" =~ ^([A-Za-z0-9._-]+)/([0-9T]+)-([0-9a-f]{8})$ || "$id" == *..* ]]; then
    echo "ERROR: id de snapshot inválido: $id" >&2; return 1
  fi
  local ibase="${BASH_REMATCH[1]}" isha="${BASH_REMATCH[3]}"
  local snap="$DIR/$id"
  [[ -f "$snap" && ! -L "$snap" && -f "$snap.path" && ! -L "$snap.path" ]] || { echo "ERROR: snapshot desconocido: $id" >&2; return 1; }
  # Integridad: el contenido debe coincidir con el sha8 del id.
  local actual; actual=$(sha256sum "$snap" | cut -c1-8)
  [[ "$actual" == "$isha" ]] || { echo "ERROR: snapshot manipulado (hash $actual != $isha): $id" >&2; return 1; }
  local target; target=$(cat "$snap.path") || { echo "ERROR: no se pudo leer $snap.path" >&2; return 1; }
  [[ -n "$target" && "$(basename "$target")" == "$ibase" ]] \
    || { echo "ERROR: destino no coincide con el snapshot ($target)" >&2; return 1; }
  [[ ! -L "$target" ]] || { echo "ERROR: destino es un symlink: $target" >&2; return 1; }
  # El .path no está autenticado: el destino debe ser una config vigilada (las
  # mismas que el hook), con ruta absoluta canónica (sin '..' ni symlinks), y
  # estar dentro del proyecto actual o ser una de las vigiladas de $HOME.
  case "$target" in
    /*/.claude/settings.json|/*/.claude/settings.local.json|/*/opencode.json|"$HOME/.savia/preferences.yaml") ;;
    *) echo "ERROR: destino fuera de las configuraciones vigiladas: $target" >&2; return 1 ;;
  esac
  local canon; canon=$(realpath -e -- "$target" 2>/dev/null || realpath -m -- "$target" 2>/dev/null) || canon=""
  if [[ "$target" == *..* || "$canon" != "$target" ]]; then
    echo "ERROR: destino no canónico (.. o symlink en la ruta): $target" >&2; return 1
  fi
  case "$target" in
    "$HOME/.claude/settings.json"|"$HOME/.claude/settings.local.json"|"$HOME/opencode.json"|"$HOME/.config/opencode/opencode.json"|"$HOME/.savia/preferences.yaml") ;;
    *)
      local root; root=$(project_root)
      [[ -n "$root" && "$target" == "$root"/* && "$target" != */.savia/preferences.yaml ]] || {
        echo "ERROR: destino fuera del proyecto actual (${root:-ninguno}): $target. Ejecuta restore desde ese proyecto (sin cambios)" >&2
        return 1
      } ;;
  esac
  if [[ -f "$target" ]]; then
    do_snapshot "$target" "$snap" >/dev/null ||{ echo "ERROR: no se pudo guardar el estado actual; sin cambios" >&2; return 1; }
  fi
  # Se sustituye la entrada con rename, sin escribir sobre el inodo existente: un
  # hardlink en el destino modificaría también el fichero enlazado fuera.
  # El rename ignora el permiso del fichero; un destino de solo lectura se respeta.
  [[ ! -e "$target" || -w "$target" ]] || { echo "ERROR: fallo al restaurar $target (solo lectura)" >&2; return 1; }
  local tmp; tmp=$(mktemp "$(dirname "$target")/.savia-restore.XXXXXX") \
    || { echo "ERROR: fallo al restaurar $target (sin temporal)" >&2; return 1; }
  if ! { cp -p "$snap" "$tmp" && mv -fT "$tmp" "$target"; }; then
    rm -f "$tmp"; echo "ERROR: fallo al restaurar $target" >&2; return 1
  fi
  cmp -s "$snap" "$target" || { echo "ERROR: la copia restaurada no coincide: $target" >&2; return 1; }
  echo "Restaurado $target desde $id"
}

case "${1:-}" in
  snapshot) shift; do_snapshot "$@" ;;
  list) shift; do_list "$@" ;;
  restore) shift; do_restore "$@" ;;
  *) usage ;;
esac
