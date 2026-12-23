#!/usr/bin/env bash
# render-unit.sh — renderiza una unidad systemd versionada sustituyendo los marcadores
# /home/savia/savia (repo), /home/savia (home) y User=/Group=savia (usuario).
# Uso: render_unit <fichero.service> <repo> <usuario> <home>   (escribe en stdout)

# Los valores se tratan como DATOS: awk los recibe por ENVIRON y sustituye con
# index()/substr(), sin construir ningun programa con ellos (auditoria 2026-12-17).
# Escape segun el campo de systemd:
#   toda linea:           % -> %%  (especificadores)
#   *Paths=:              sin escapes C (systemd no los aplica): el elemento con espacios va entre
#                         comillas dobles; una comilla doble en la ruta se rechaza
#   Documentation=:       espacio -> %%20 (URL)
#   Exec*= y Environment= \ -> \\, espacio -> \s, " -> \", ' -> \', ; -> \; ; en Exec* tambien $ -> $$
# Se rechazan caracteres de control (saltos de linea incluidos) en repo, usuario y home.
render_unit() {
  local file="$1" repo="$2" user="$3" home="$4"
  if [ -z "$file" ] || [ ! -f "$file" ]; then
    echo "render_unit: unidad inexistente: $file" >&2; return 1
  fi
  if [ -z "$repo" ] || [ -z "$user" ] || [ -z "$home" ]; then
    echo "render_unit: repo, usuario y home son obligatorios (home vacio: usuario inexistente?)" >&2
    return 1
  fi
  local v
  for v in "$repo" "$user" "$home"; do
    if [[ "$v" =~ [[:cntrl:]] ]]; then
      echo "render_unit: caracteres de control no permitidos en repo, usuario o home" >&2
      return 1
    fi
  done
  if ! [[ "$user" =~ ^[A-Za-z_][A-Za-z0-9_.-]*\$?$ ]]; then
    echo "render_unit: nombre de usuario no valido: $user" >&2; return 1
  fi
  if ! grep -qE '/home/savia|^User=savia|^Group=savia' "$file"; then
    echo "render_unit: la unidad no contiene ningun marcador (/home/savia, User=savia): $file" >&2
    return 1
  fi
  RU_REPO="$repo" RU_USER="$user" RU_HOME="$home" awk '
    function rep(s, pat, val,   out, i) {
      out = ""
      while ((i = index(s, pat)) > 0) { out = out substr(s, 1, i - 1) val; s = substr(s, i + length(pat)) }
      return out s
    }
    function esc(v, mode,   o, i, c) {
      o = ""
      for (i = 1; i <= length(v); i++) {
        c = substr(v, i, 1)
        if (c == "%") o = o "%%"
        else if (mode == 4 && c == " ") o = o "%%20"
        else if ((mode == 1 || mode == 2) && c == "\\") o = o "\\\\"
        else if ((mode == 1 || mode == 2) && c == " ") o = o "\\s"
        else if ((mode == 1 || mode == 2) && c == "\"") o = o "\\\""
        else if ((mode == 1 || mode == 2) && c == "\047") o = o "\\\047"
        else if ((mode == 1 || mode == 2) && c == ";") o = o "\\;"
        else if (mode == 2 && c == "$") o = o "$$"
        else o = o c
      }
      return o
    }
    BEGIN { R = ENVIRON["RU_REPO"]; U = ENVIRON["RU_USER"]; H = ENVIRON["RU_HOME"] }
    {
      mode = 0
      if ($0 ~ /^Exec[A-Za-z]*=/) mode = 2
      else if ($0 ~ /^Environment=/) mode = 1
      else if ($0 ~ /^[A-Za-z]*Paths=/) mode = 3
      else if ($0 ~ /^Documentation=/) mode = 4
      if (mode == 3) {
        # systemd no aplica escapes C en *Paths=: el elemento de la lista que lleva
        # la ruta sustituida va entre comillas dobles si la ruta contiene espacios.
        # && liga antes que ||; sin "((", que el lint aritmético lee como bash
        if (index($0, "/home/savia/savia") && index(R, "\"") || index($0, "/home/savia") && index(H, "\"")) {
          print "render_unit: comillas dobles no permitidas en rutas de *Paths=" > "/dev/stderr"; bad = 1; exit 1
        }
        eq = index($0, "=")
        n = split(substr($0, eq + 1), tok, " ")
        line = substr($0, 1, eq)
        for (k = 1; k <= n; k++) {
          t = rep(tok[k], "/home/savia/savia", "\001R\001")
          t = rep(t, "/home/savia", esc(H, mode))
          t = rep(t, "\001R\001", esc(R, mode))
          if (t != tok[k] && index(t, " ")) t = "\"" t "\""
          line = line (k > 1 ? " " : "") t
        }
        print line
        next
      }
      line = rep($0, "/home/savia/savia", "\001R\001")
      line = rep(line, "/home/savia", esc(H, mode))
      line = rep(line, "\001R\001", esc(R, mode))
      if (line ~ /^User=savia/) line = "User=" U substr(line, 10)
      else if (line ~ /^Group=savia/) line = "Group=" U substr(line, 11)
      print line
    }' "$file"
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
