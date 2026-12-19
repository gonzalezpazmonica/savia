---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/always-on-runner.sh` y `scripts/implementation-readiness.sh`: un dato nunca forma parte del texto de un programa (lecciones L2 y L5). El JSON de salida se monta con `jq --arg` y los programas de Python reciben los datos por argv, así que un id de detector, una ruta o un estado de spec con comillas, `\` o `'''` ya no rompen el JSON ni cambian el `status` o la `banda` que lee el siguiente paso. Arreglo de raíz asociado: en el runner, `'disabled': false` interpolado en Python daba `NameError`, el estado de error quedaba vacío y un detector nunca llegaba a desactivarse tras tres fallos; ahora sí. En readiness, una ruta de spec con comilla simple dejaba de escribir el registro de auditoría. Tests en `tests/test-runner-readiness-dato.bats`.
