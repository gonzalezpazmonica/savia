---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/update.sh install` falla cerrado: un path protegido (directorio incluido) con datos locales sin ignorar aborta antes de tocar el árbol (rc=1). Si `stash pop` falla tras el pull, termina con rc=3 (estado parcial), no anuncia «completada» ni afirma que los datos están intactos. El stash se detecta por el cambio de `refs/stash` y no por el texto de git, que con git en español nunca restauraba los cambios locales. Tests con remoto git sintético en `scripts/test-update-system.sh` (rc y efectos).
