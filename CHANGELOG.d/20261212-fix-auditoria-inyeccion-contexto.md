---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de inyección de contexto. Un enlace simbólico dentro del repo que apunta fuera ya no hereda el nivel de confianza interno: se clasifica por el destino real, también en macOS (si `realpath` no admite `-m` se prueba sin él y, si falta, con python3; solo se marca no verificable cuando nada resuelve). La memoria activa enlazada a `~/.savia-memory` sigue siendo N3; un enlace de esa carpeta hacia cualquier otro sitio no lo es.
- El sello de origen de las lecturas ya no se deja engañar: la ruta va como texto JSON de una línea (una ruta con saltos de línea no abre campos nuevos), el encabezado declara el contenido como datos no confiables y un cuerpo que empieza por `---origin` no evita el sello real. Lo mismo en el puerto de OpenCode. El arranque (ya endurecido en main para nido y entorno; el parche rehecho aporta el aborto sin propuestas activas y el sello) escapa los nombres de rama, nido y ruta del workspace, así que ni rompen el JSON ni ejecutan órdenes al cargar el fichero de entorno, y un arranque sin propuestas de aprendizaje activas ya no aborta.
