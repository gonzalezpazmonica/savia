---
version_bump: patch
section: Fixed
---

### Fixed

- `hook-pii-gate.sh` (auditoría externa context-sanitize r2): ya no deja pasar correos de gmail, outlook o github (solo se excluyen direcciones de prueba completas), detecta teléfonos, escanea también la forma normalizada (caracteres invisibles) y falla cerrado si git, un blob o el normalizador fallan; los nombres de fichero se leen con NUL. `normalize.py` ya no usa un scorer de homoglifos alternativo con otras ponderaciones: si el principal no carga, el error es bloqueante.
