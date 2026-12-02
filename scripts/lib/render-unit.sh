#!/usr/bin/env bash
# render-unit.sh — renderiza una unidad systemd versionada sustituyendo los marcadores
# /home/savia/savia (repo), /home/savia (home) y User=/Group=savia (usuario).
# Uso: render_unit <fichero.service> <repo> <usuario> <home>   (escribe en stdout)

_render_unit_escape() { printf '%s' "$1" | sed 's/[\\|&]/\\&/g'; }

render_unit() {
  local file="$1" repo="$2" user="$3" home="$4"
  if [ -z "$file" ] || [ ! -f "$file" ]; then
    echo "render_unit: unidad inexistente: $file" >&2; return 1
  fi
  if [ -z "$repo" ] || [ -z "$user" ] || [ -z "$home" ]; then
    echo "render_unit: repo, usuario y home son obligatorios (home vacio: usuario inexistente?)" >&2
    return 1
  fi
  local r u h
  r=$(_render_unit_escape "$repo"); u=$(_render_unit_escape "$user"); h=$(_render_unit_escape "$home")
  sed -e "s|/home/savia/savia|$r|g" -e "s|/home/savia|$h|g" \
      -e "s|^User=savia|User=$u|" -e "s|^Group=savia|Group=$u|" "$file"
}
