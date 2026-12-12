---
version_bump: patch
section: Fixed
---

### Fixed

- Motor de pipelines: una etapa `agent` no ejecutada (`unsupported`) ya no deja pasar a las etapas que dependen de ella (solo `success` abre la puerta); el runner rechaza nombres de etapa inseguros, ejecuta los comandos con entorno mínimo (`PIPELINE_ENV_ALLOW` para permitir variables) y `pipefail`, y limpia su fichero temporal. Los nombres de etapa entre comillas siguen funcionando y el nombre del pipeline vuelve a mostrarse.
