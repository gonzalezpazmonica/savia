---
version_bump: patch
section: Fixed
---

### Fixed

- La exportación de cúpulas lee el frontmatter como YAML: una clave `confidentiality` duplicada, un frontmatter roto o sin cierre o un valor no textual cuentan como nivel desconocido y la nota no sale (antes mandaba la primera línea y una nota N1 + N3 salía con `--max-level N2`). Requiere PyYAML; si falta, el export aborta y lo dice.
- La exportación filtra además lo que el motor pone en cuarentena: clave camuflada con BOM o con un control, nivel con caracteres prohibidos (incluido el salto final de un bloque `|`) y saltos de línea que solo interpreta el analizador de Python (CR suelto, NEL, U+2028, U+2029).
- La escritura de notas en cúpulas repite hasta escribir todo el contenido y falla si no avanza, para no firmar una nota a medias.
- El test de rutas personales de SPEC-188 F4 busca el patrón genérico en lugar de un nombre concreto.
