---
version_bump: patch
section: Fixed
---

### Fixed

- El guard de inyección de instrucciones ya no se salta con un doble espacio, con la frase en español, con un comentario HTML partido en varias líneas, con caracteres invisibles (U+2060 y similares), con un fichero .yaml ni leyendo el fichero con `cat` desde Bash. Además revisa lo que devuelven WebFetch, las herramientas MCP y `gh pr view`/`gh issue view`/`curl`/`cat`. El guard de Claude Code y el de OpenCode usan ahora la misma lista de patrones y un test comprueba que deciden lo mismo.
