# Localiza los binarios de Postgres para los tests "pg:".
# Orden: PG_BIN, initdb en PATH, instalación de paquete (/usr/lib/postgresql/<ver>/bin, la más nueva;
# es donde la imagen de los runners de GitHub deja Postgres sin ponerlo en PATH).
# Imprime el directorio y devuelve 0; sin binarios, devuelve 1.
pg_find_bin() {
  local d
  if [ -n "${PG_BIN:-}" ] && [ -x "$PG_BIN/initdb" ]; then printf '%s\n' "$PG_BIN"; return 0; fi
  if command -v initdb >/dev/null 2>&1; then dirname "$(command -v initdb)"; return 0; fi
  d="$(find "${PG_LIB_ROOT:-/usr/lib/postgresql}" -mindepth 2 -maxdepth 2 -name bin -type d 2>/dev/null \
        | while read -r b; do [ -x "$b/initdb" ] && printf '%s\n' "$b"; done | sort -V | tail -n 1)"
  [ -n "$d" ] || return 1
  printf '%s\n' "$d"
}
