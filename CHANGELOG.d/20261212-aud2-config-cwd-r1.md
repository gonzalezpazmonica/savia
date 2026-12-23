---
version_bump: patch
section: Fixed
---

### Fixed

- Revisión de la auditoría de config/cwd: el test de limpieza del estado de cwd vuelve a comprobar el fichero real y exige que exista antes de salir del proyecto; el test del plugin de OpenCode ejerce `configSnapshot` con un script trampa y restaura el entorno; el hook de cwd revalida el directorio de estado tras `mkdir` y borra su temporal si falla el `mv`; se elimina una variable muerta de `config-snapshot-hook.sh`.
