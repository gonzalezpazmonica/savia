---
version_bump: patch
section: Fixed
---

### Fixed

- La puerta de confirmación de escrituras en Azure DevOps (Rule 3) llega a `main`: `ado-bridge.sh post|patch` y `azdevops-queries.sh update` se bloquean sin una aprobación firmada (`ado-approve.sh`, `lib/ado-confirm.sh`), y el literal WIQL escapa los parámetros externos. Integra los ficheros de producción de la rama `agent/fix-20261211-aud2-integraciones-pm` y los tests independientes de Codex (`tests/test-ado-confirm-codex.bats`, 6 casos). El aviso de bloqueo muestra el comando de aprobación en la última línea para poder extraer el identificador de forma fiable.
