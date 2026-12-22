---
version_bump: patch
section: Fixed
---

### Fixed

- La exportación de cúpulas lee el frontmatter como YAML: una clave `confidentiality` duplicada, un frontmatter roto o sin cierre o un valor no textual cuentan como nivel desconocido y la nota no sale (antes mandaba la primera línea y una nota N1 + N3 salía con `--max-level N2`). Requiere PyYAML.
- La escritura de notas en cúpulas repite hasta escribir todo el contenido y falla si no avanza, para no firmar una nota a medias.
- El test de rutas personales de SPEC-188 F4 busca el patrón genérico en lugar de un nombre concreto.
