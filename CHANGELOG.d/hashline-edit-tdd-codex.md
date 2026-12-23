---
version_bump: patch
section: Fixed
---

### Fixed

- `hashline-edit.sh`: el reemplazo viaja como argumento y en bytes (comillas, barras, `$(...)` y bytes no UTF-8 quedan literales), la escritura va bajo `flock` (dos ediciones simultáneas conservan ambos cambios), un fallo inesperado del guard aborta con exit 3 sin tocar el fichero y admite un cuarto argumento opcional con el hash esperado para rechazar cambios concurrentes
- `hashline-guard.sh check`: acepta anclas sin cambios en la primera y la última línea del fichero (contexto recortado a 2 líneas)
