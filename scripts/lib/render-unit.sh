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
  # Un salto de linea o retorno de carro inyectaria directivas en la unidad systemd.
  local v
  for v in "$repo" "$user" "$home"; do
    case "$v" in
      *$'\n'*|*$'\r'*)
        echo "render_unit: repo, usuario y home no pueden contener saltos de linea" >&2; return 1 ;;
    esac
  done
  local r u h
  r=$(_render_unit_escape "$repo"); u=$(_render_unit_escape "$user"); h=$(_render_unit_escape "$home")
  sed -e "s|/home/savia/savia|$r|g" -e "s|/home/savia|$h|g" \
      -e "s|^User=savia|User=$u|" -e "s|^Group=savia|Group=$u|" "$file"
}

# render_unit_to <destino> <fichero.service> <repo> <usuario> <home>
# Renderiza a un temporal y mueve al destino solo si el render sale bien:
# un fallo no trunca ni deja vacia la unidad existente.
render_unit_to() {
  local dest="$1"; shift
  local tmp
  tmp=$(mktemp "${dest}.XXXXXX") || return 1
  if render_unit "$@" > "$tmp"; then
    mv -f "$tmp" "$dest"
  else
    command rm -f "$tmp"
    return 1
  fi
}
