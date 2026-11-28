---
version_bump: patch
section: Fixed
---

### Fixed

- El guard de inyección de instrucciones ya no se salta con un doble espacio, con la frase en español, con un comentario HTML partido en varias líneas, con caracteres invisibles (U+2060 y similares), con un fichero .yaml ni leyendo el fichero con `cat` desde Bash. Además revisa lo que devuelven WebFetch, las herramientas MCP y `gh pr view`/`gh issue view`/`curl`/`cat`. El guard de Claude Code y el de OpenCode usan ahora la misma lista de patrones y un test comprueba que deciden lo mismo.
- Tras la revisión, el guard trata como propio cualquier worktree del mismo repo (y el checkout principal visto desde un worktree), siempre que el repo le devuelva el puntero. Así los `tests/` de otro worktree ya no bloquean, y un `.git` falso que apunte al repo no basta para quedar exento.
- Cuenta como lectores `sed`, `awk`, `grep`, `rg`, `strings`, `base64`, `xxd`, `od`, `rev` y `fold`, sin confundir su script o su patrón con el fichero. La salida de `grep -r` sobre un directorio no se escanea.
- Sigue los `cd` y `pushd` de la orden. Si el destino no se puede resolver, la ruta relativa se trata como opaca y se escanea la salida.
- Escanea por bloques solapados más allá de 4 MB. Por encima de 32 MB, medidos en bytes, bloquea (fail-closed) en vez de truncar.
- Normaliza los homoglifos cirílicos y griegos. El patrón de evasión del modelo exige una petición explícita, así que una búsqueda o una spec que solo hable del tema ya no bloquea.
