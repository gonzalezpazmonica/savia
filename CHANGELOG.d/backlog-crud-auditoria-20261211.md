---
version_bump: patch
section: Fixed
---

### Fixed

- backlog-crud: proyecto contenido en projects/ (sin realpath -m, portátil a macOS), ID exacto, escritura atómica con modo copiado por cp -p (sin chmod --reference), JSON serializado, state literal y errores de grep propagados; el resolver ausente aborta con error claro (auditoría 2026-12-11).
