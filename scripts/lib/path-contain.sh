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
# El lint scripts/path-contain-lint.sh da por contenida una variable de un `rm -rf`
# cuando antes, en el mismo fichero, aparece `require_contained ... "$VAR"`.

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
