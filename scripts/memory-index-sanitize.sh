#!/usr/bin/env bash
# memory-index-sanitize.sh — saneamiento único de campos del índice MEMORY.md.
# Se carga con `source`; lo usan _update_memory_index (memory-store.sh) y
# memory-index-rebuild.sh, para que ambos caminos escriban lo mismo.
#
# MEMORY.md se carga en el arranque: un campo con \n inyectaría líneas de
# instrucciones. Cualquier carácter de control (incluidos \n, \r, ESC, TAB)
# pasa a espacio. También C1 (U+0080-U+009F, p. ej. NEL U+0085) y
# U+2028/U+2029, que algunos lectores tratan como salto de línea.
_strip_index_ctrl() {
    printf '%s' "$1" | LC_ALL=C tr '\000-\037\177' ' ' \
        | LC_ALL=C sed -e 's/\xc2[\x80-\x9f]/ /g' -e 's/\xe2\x80[\xa8\xa9]/ /g'
}
