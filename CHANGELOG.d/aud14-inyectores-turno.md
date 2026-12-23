---
version_bump: patch
section: Fixed
---

### Fixed

- Inyectores de contexto: el `@include` de un mapa ACM ya no sale del árbol del fichero raíz (rutas con `..`, absolutas o enlaces simbólicos se ignoran), y el resumen de un STUB de context-drop se sanea (sin comillas, `<`, `>` ni saltos de línea) y se marca como contenido no confiable (auditoría de inyectores de turno)
