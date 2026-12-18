---
version_bump: patch
section: Fixed
---

### Fixed

- Los hooks `validate-layer-contract`, `plan-gate` y `dual-estimation-gate` leen también el esquema de Copilot CLI (`toolArgs` como cadena JSON con `path` o `file_path`). Sin esto, el contrato de capas, que ahora falla cerrado, habría bloqueado todas las ediciones en Copilot CLI y los avisos de los otros dos saldrían en cada edición. Sin ruta legible en ninguno de los dos esquemas, el contrato de capas sigue bloqueando. `dual-estimation-gate` ya no depende de que el JSON llegue sin espacios.
