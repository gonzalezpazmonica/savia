---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lib/ado-confirm.sh`: los intérpretes de Python de la puerta de confirmación de Azure DevOps arrancan ahora con `-I` (modo aislado). Antes cargaban `sitecustomize` desde `PYTHONPATH` o desde el directorio de usuario, de modo que un módulo podía imprimir `HUMANO` y abrir `ado-approve.sh --init` bajo un agente. Los tests cubren ese vector y el corte a los 5 s de un intérprete colgado.
