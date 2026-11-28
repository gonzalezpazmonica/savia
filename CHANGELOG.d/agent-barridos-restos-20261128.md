---
version_bump: patch
section: Fixed
---

### Fixed

- Restos de los barridos de seguridad del 27-11:
  - `credential-proxy.sh` ya no pone el PAT en la línea de órdenes (antes iba en `sed`, en la URL de `git clone`, en `git -c credential.helper` y en `curl -H`, visible con `ps` para cualquier usuario). Git lo recibe de un helper que lo lee del entorno y curl de una configuración por stdin. De paso: el helper de `git-push` nunca se llamaba y la cabecera Basic de Azure DevOps codificaba mal `:PAT`.
