---
version_bump: patch
section: Fixed
---

### Fixed
- handback-resolve.sh: `SAVIA_HANDBACK_PARENT` solo admite nodos de la cadena de escalado (otro valor: exit 5). Límite conocido: rechaza nombres inventados, pero no comprueba quién invocó de verdad al subagente, así que un nombre válido y falso pasa.
- handback-resolve.sh: ni los argumentos ni la ruta ya resuelta pueden inyectar campos en el artefacto; `--motivo` queda limitado a letras ASCII, dígitos, `_` y `-`.
- agent-depth-limit.sh: un `--max-depth` no decimal sale con error de uso en vez de dar PASS.
