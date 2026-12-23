---
version_bump: patch
section: Security
---

### Security

- **`scripts/confidentiality-sign.sh`**: descarta las variables `GIT_*` y `CDPATH` heredadas y lee desde su propia raíz, no desde el directorio actual. Así `verify` y `verify-main` se refieren siempre a su propio repositorio; `verify-main` solo consulta otro si se le indica con `--repo` o `SAVIA_GH_REPO`. El servidor de la API lo sigue decidiendo la configuración de `gh` (por ejemplo `GH_HOST`). Test en `tests/test-git-env-autoridad.bats`.
