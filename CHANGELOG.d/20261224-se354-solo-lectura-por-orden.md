---
version_bump: minor
section: Changed
---

### Changed

- Modo de solo lectura (SE-354): pasa de bloquear una lista de órdenes a **permitir solo una lista corta de consultas** (ficheros y texto, consultas de `git` y de `gh`). Orden u opción desconocida, sustituciones, variables, envoltorios, intérpretes, redirecciones a fichero y líneas que no se pueden analizar se bloquean con un mensaje que dice qué parte no vale y qué usar. Antes pasaban, por ejemplo, `git fetch`, `python3 -c`, `awk` o `bash script.sh`; ya no. El modo `full` no cambia.
- Ampliar la lista: entrada en `scripts/lib/readonly_command_judge.py`, pruebas y PR. No hay variable de entorno que la amplíe.
