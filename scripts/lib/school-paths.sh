#!/usr/bin/env bash
# scripts/lib/school-paths.sh — rutas de Savia School sin enlaces simbólicos.
#
# Uso (source), con die() ya definida por el consumidor:
#   source "$SCRIPT_DIR/lib/school-paths.sh"
#   root="$(school_resolve_root "$SCHOOL_BASE")"   # una sola vez, al empezar
#   school_require "$root" classroom/alu01 classroom/alu01/progress.md
#
# La raíz puede ser un enlace (configuración válida): se resuelve al empezar.
# Por debajo de ella ningún componente puede serlo, ni siquiera colgando.
#
# LÍMITE: comprobar y escribir son operaciones distintas. Un proceso que sustituya
# un componente por un enlace entre ambas no se detecta aquí. El borrado sí queda
# cubierto: se hace con safe_rm_rf (por descriptores, sin seguir enlaces).

source "$(dirname -- "${BASH_SOURCE[0]}")/path-contain.sh"

school_resolve_root() { realpath -m -- "${1}/school-savia"; }

# school_path_ok ROOT REL: 0 si ROOT/REL no atraviesa ni es un enlace y queda
# dentro de ROOT. No escribe nada; falla cerrado.
school_path_ok() {
  local root="${1-}" rel="${2-}" cur part
  local -a parts
  [[ -n "$root" && -n "$rel" && "$rel" != /* && "/$rel/" != *"/../"* && "$rel" != *$'\n'* ]] || return 1
  IFS=/ read -ra parts <<< "$rel"
  cur="$root"
  for part in "${parts[@]}"; do
    cur="$cur/$part"
    [ ! -L "$cur" ] || return 1
  done
  require_contained "$root" "$root/$rel"
}

# school_require ROOT REL...: comprueba todas las rutas antes de que el
# consumidor escriba nada; termina con error en la primera que no sirva.
school_require() {
  local root="$1" rel
  shift
  for rel in "$@"; do
    school_path_ok "$root" "$rel" || die "Unsafe path (symlink or outside School): ${rel}"
  done
}
