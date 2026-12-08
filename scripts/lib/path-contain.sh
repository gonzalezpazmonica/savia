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

# safe_rm_rf ROOT PATH: borrado recursivo que comprueba la contención AL EJECUTARSE.
# Es la única forma de borrar recursivamente una ruta con expansión de variable:
# el lint (scripts/path-contain-lint.sh) marca cualquier otro borrado recursivo cuyo
# argumento lleve `$x`, `${x}` o `$(…)`. No hay análisis de flujo: la comprobación y
# el borrado son la misma función, así que no puede haber nada entre ambas.
# Solo borra si PATH, resuelto con `realpath -m` (sigue enlaces simbólicos), queda
# estrictamente dentro de ROOT (que debe ser un directorio existente y distinto de `/`).
# Rechaza, sin borrar nada y con rc=1: argumentos vacíos, `..` en cualquiera de las dos
# rutas, ROOT inexistente, PATH igual a ROOT o fuera de ROOT (también por un enlace que
# sale). Una PATH contenida que no existe es un no-op con rc=0. Se borra la ruta resuelta.
safe_rm_rf() {
  local root="${1-}" path="${2-}" r p
  [[ $# -eq 2 && -n "$root" && -n "$path" ]] || return 1
  # `..` literal: ni se resuelve ni se acepta.
  [[ "/$root/" != *"/../"* && "/$path/" != *"/../"* ]] || return 1
  command -v realpath >/dev/null 2>&1 || return 1
  r="$(realpath -m -- "$root" 2>/dev/null)" || return 1
  p="$(realpath -m -- "$path" 2>/dev/null)" || return 1
  [[ -n "$r" && -n "$p" && "$r" == /* && "$p" == /* ]] || return 1
  [[ "$r" != "/" && -d "$r" ]] || return 1
  [[ "$p" != "$r" && "$p" == "$r/"* ]] || return 1
  rm -rf -- "$p"
}
