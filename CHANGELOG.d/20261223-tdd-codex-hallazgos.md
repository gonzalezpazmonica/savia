---
version_bump: patch
section: Fixed
---

### Fixed

- El servidor WiFi de ZeroClaw ejecutaba una orden aunque la petición trajera `Content-Length` dos veces con valores distintos. Ahora esa petición se cierra sin ejecutar nada.
- Entran en `tests/` tres suites independientes escritas por Codex (profundidad y relevo, WiFi de ZeroClaw y frontmatter de cúpulas de proyecto). La de cúpulas cubre que una nota N1 escrita a través de un enlace simbólico se rechace; el arreglo del hook va en un parche aparte.
