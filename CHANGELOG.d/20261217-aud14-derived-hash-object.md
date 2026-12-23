---
version_bump: patch
section: Fixed
---

La clave de frescura de los derivados (`scripts/derived.sh key`) ya no da por buena una clave cuando falla la consulta de hash de git: antes el error se perdía y la clave salía sin el contenido de los generadores ni de los ficheros modificados, de modo que un sello viejo podía pasar por fresco. Ahora falla cerrado, devuelve error y `ensure` no sella.
