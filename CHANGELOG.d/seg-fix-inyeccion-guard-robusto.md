---
version_bump: patch
section: Fixed
---

### Fixed

- El guard de inyección de instrucciones ya no se salta con un doble espacio, con la frase en español, con un comentario HTML partido en varias líneas, con caracteres invisibles (U+2060 y similares), con un fichero .yaml ni leyendo el fichero con `cat` desde Bash. Además revisa lo que devuelven WebFetch, las herramientas MCP y `gh pr view`/`gh issue view`/`curl`/`cat`. El guard de Claude Code y el de OpenCode usan ahora la misma lista de patrones y un test comprueba que deciden lo mismo.
- Tras la revisión, el guard trata como propio cualquier worktree del mismo repo (y el checkout principal visto desde un worktree), siempre que el repo le devuelva el puntero. Así los `tests/` de otro worktree ya no bloquean, y un `.git` falso que apunte al repo no basta para quedar exento.
- Cuenta como lectores `sed`, `awk`, `grep`, `rg`, `strings`, `base64`, `xxd`, `od`, `rev` y `fold`, sin confundir su script o su patrón con el fichero. La salida de `grep -r` sobre un directorio no se escanea.
- Sigue los `cd` y `pushd` de la orden, también dentro de `( … )`, de `{ …; }` y tras `then` o `do`. El `cd` de un paréntesis deja de valer al cerrarlo, como en la shell. Si el destino no se puede resolver, la ruta relativa se trata como opaca y se escanea la salida.
- Límites conocidos: siguen sin escanearse `bash -c 'cat F'`, `python3 -c 'open(F)'`, copiar el fichero y leer la copia, `grep -r` sobre un directorio y otros lectores menos comunes (`paste`, `comm`, `join`, `split`…). Una opción que el guard cree que lleva valor puede tapar el fichero que la sigue (`sort -n F`).
- Escanea por bloques solapados más allá de 4 MB. Por encima de 32 MB, medidos en bytes, bloquea (fail-closed) en vez de truncar. El tope vale para todo lo que escanea: un fichero leído con Read o con un lector de Bash, dentro o fuera del workspace, y la salida de WebFetch, MCP o Bash.
- Normaliza los homoglifos cirílicos y griegos. El patrón de evasión del modelo exige una petición explícita, así que una búsqueda o una spec que solo hable del tema ya no bloquea.
- Tercera revisión: un byte NUL al principio de un fichero ya no hace que se salte el escaneo (el guard anterior sí lo bloqueaba). Un fichero con NUL se escanea sin ellos, lo que cubre también los ficheros en UTF-16, pero solo sus tiras de texto, como hace `strings`. Así una imagen de varios MB no agota el tiempo del guard. En ese modo un invisible suelto no bloquea, porque un binario real los contiene por azar. Sí bloquea una tira de caracteres de etiqueta (U+E0000-E007F), que es como se esconde texto en ellos.
- Reconoce los envoltorios `timeout`, `nice`, `stdbuf` y `xargs` con sus opciones, y también `env -i` o el de elevación con `-u` delante de un lector. Cuenta como lectores `sort`, `cut`, `diff` y `jq`. Con `xargs` delante de un lector no se sabe qué ficheros lee, así que se escanea la salida.
- El aviso y el log de auditoría (`output/injection-audit.jsonl`) citan la orden sin credenciales: cabeceras de autorización, tokens en la URL, `usuario:clave` y prefijos de tokens conocidos salen como `***`.
- Recuperación si el motor falla: el guard bloquea entonces toda orden Bash (fail-closed), también la que serviría para arreglarlo. Read también queda bloqueado, pero Edit no pasa por él, así que el arreglo se hace editando `scripts/injection-scan.py` o `scripts/lib/injection-patterns.json` con Edit, o desde una terminal fuera de la sesión. Para comprobarlo: `python3 -I scripts/injection-scan.py scan-stdin </dev/null`.
