#!/usr/bin/env bash
# scripts/lib/path-contain.sh — L13: contención de rutas derivadas de identificadores.
#
# Uso (source):
#   source "$SCRIPT_DIR/lib/path-contain.sh"
#   require_safe_id "$run_id"            || { echo "ERROR: id no válido" >&2; exit 1; }
#   require_contained "$ROOT" "$path"    || { echo "ERROR: ruta fuera de ROOT" >&2; exit 1; }
#
# Las dos funciones devuelven 0 si el valor es seguro y 1 si no; no escriben nada:
# el mensaje de error es del consumidor. Fallan cerrado: ante la duda, rechazan.
#
#   safe_rm_rf "$ROOT" "$path"           || { echo "ERROR: no se borra $path" >&2; exit 1; }
#
# Borrar recursivamente una ruta con variable: solo con safe_rm_rf. El lint
# scripts/path-contain-lint.sh marca cualquier otro `rm -r…` con `$x`, `${x}` o `$(…)`.

# Un identificador es un único componente de ruta: [A-Za-z0-9._-]+, sin `..`
# y distinto de `.`. Rechaza vacío, barras, espacios y saltos de línea.
require_safe_id() {
  local v="${1-}"
  [[ -n "$v" ]] || return 1
  [[ "$v" =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  [[ "$v" != *..* ]] || return 1
  [[ "$v" != "." ]] || return 1
  return 0
}

# require_contained ROOT PATH: resuelve ambos con `realpath -m` (sigue los
# enlaces simbólicos que existan) y exige que PATH resuelto sea ROOT o empiece
# por ROOT/. Un enlace dentro de ROOT que apunta fuera queda fuera.
require_contained() {
  local root="${1-}" path="${2-}" r p
  [[ -n "$root" && -n "$path" ]] || return 1
  command -v realpath >/dev/null 2>&1 || return 1
  r="$(realpath -m -- "$root" 2>/dev/null)" || return 1
  p="$(realpath -m -- "$path" 2>/dev/null)" || return 1
  [[ -n "$r" && -n "$p" && "$r" == /* && "$p" == /* ]] || return 1
  [[ "$r" == "/" ]] && return 0
  [[ "$p" == "$r" || "$p" == "$r/"* ]] || return 1
  return 0
}

# require_no_symlink ROOT REL: REL es relativa a ROOT, sin `..` ni barra inicial, y
# ningún componente existente (directorio intermedio ni el último) es un enlace
# simbólico. Evita escribir a través de un enlace plantado en un repo clonado.
# Los componentes que aún no existen se aceptan. Falla cerrado.
require_no_symlink() {
  local root="${1-}" rel="${2-}" cur part
  [[ -n "$root" && -n "$rel" && -d "$root" ]] || return 1
  [[ "$rel" != /* && "/$rel/" != *"/../"* ]] || return 1
  [[ "$rel" != *$'\n'* ]] || return 1
  [[ ! -L "$root" ]] || return 1
  cur="$root"
  local IFS=/
  for part in $rel; do
    [[ -z "$part" || "$part" == "." ]] && continue
    cur="$cur/$part"
    [[ ! -L "$cur" ]] || return 1
  done
  return 0
}

# safe_rm_rf ROOT PATH: borrado recursivo contenido, sin carrera entre comprobar y borrar.
# Es la única forma de borrar recursivamente una ruta con expansión de variable: el lint
# (scripts/path-contain-lint.sh) marca cualquier otro borrado recursivo cuyo argumento lleve
# `$x`, `${x}` o `$(…)`. Delega en scripts/lib/safe_rmtree.py (python3 -I), que abre ROOT y
# cada componente con O_NOFOLLOW sobre descriptores y borra con dir_fd: validación y borrado
# son la misma operación, así que cambiar un antecesor por un enlace no saca el borrado de ROOT.
# Rechaza, sin borrar nada y con rc=1: argumentos vacíos, `..`, ROOT inexistente o `/`,
# PATH igual a ROOT o fuera de ROOT, cualquier enlace simbólico en el camino bajo ROOT (también el último componente), y la
# falta de python3 (falla cerrado). Una PATH contenida que no existe es un no-op con rc=0.
safe_rm_rf() {
  local root="${1-}" path="${2-}" here
  [[ $# -eq 2 && -n "$root" && -n "$path" ]] || return 1
  [[ "/$root/" != *"/../"* && "/$path/" != *"/../"* ]] || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  # dirname (no `%/*`): cargada sin barra (`source path-contain.sh`), `%/*` devolvía el propio fichero.
  here="$(dirname -- "${BASH_SOURCE[0]}")" || return 1
  [[ -f "$here/safe_rmtree.py" ]] || return 1
  python3 -I "$here/safe_rmtree.py" "$root" "$path" || return 1
}
