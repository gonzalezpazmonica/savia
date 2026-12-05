---
version_bump: patch
section: Fixed
---

### Fixed

- El gate de soberanía (bash y OpenCode) ya no exime un destino por estar ignorado cuando es un symlink hacia un fichero público: se resuelve el destino real antes de preguntar a git, y un enlace colgante o no resoluble escanea. Antes `output/link.md` apuntando a un fichero versionado dejaba pasar una credencial.
- La extracción de bloques Base64 para en el tope (perezosa, `finditer` en bash y `matchAll` en OpenCode) en vez de materializar todos los bloques antes de comprobar el límite. Regresión añadida para ALLOW/WARN del clasificador con código de salida de error.
