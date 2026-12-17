---
version_bump: patch
section: Fixed
---

### Fixed

- El escáner de inyección bloquea un fichero de contexto que no existe o no se puede leer, citando la ruta, en el guard de Python y en el de OpenCode. Los ficheros especiales (`/dev/null`, `/dev/stdin`, tuberías) y los directorios no cuentan como ficheros leídos y no bloquean.
