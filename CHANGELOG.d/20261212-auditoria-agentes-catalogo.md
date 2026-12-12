---
version_bump: patch
section: Fixed
---

### Fixed

- El convertidor de agentes a OpenCode ya no oculta cambios en los permisos de subagentes (`permission.task.allowlist`): una lista ampliada en el destino se detecta como deriva. Un destino con lista vacía sigue valiendo si la fuente no declara ninguna.
- `--apply` del convertidor se niega a escribir o borrar a través de un symlink en el destino (antes `rsync --delete` podía borrar ficheros fuera del árbol). Se permite el enlace versionado que apunta a la propia fuente.
- `--check` del convertidor ya no dice «in sync» cuando no hay ningún agente fuente.
- `agents-catalog-sync.sh --check` compara el contenido de las filas con lo generado, no solo cuántas hay. Al activarlo salió deriva real en las descripciones del catálogo y se ha regenerado.
