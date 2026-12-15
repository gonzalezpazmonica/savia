---
version_bump: patch
section: Fixed
---

### Fixed

- Soberanía (auditoría externa, revisión r1): el pre-commit descomprime zip/docx/xlsx/pptx/jar, PDF con FlateDecode y gzip/bz2/xz (`scripts/sovereignty-expand-binary.py`) antes de buscar credenciales, y bloquea el contenedor que no puede inspeccionar (corrupto, cifrado, enorme). La caché del clasificador revalida tipos y reemite el veredicto con `emit_json`, sin claves extra. `sovereignty-switch.sh local` trata una lista de modelos vacía como «sin Ollama».
