---
version_bump: patch
section: Fixed
---

### Fixed

- `memvid-backup restore` valida los miembros del tar (sin rutas absolutas, `..`, enlaces ni dispositivos), extrae con `filter='data'` y no sobrescribe ficheros existentes sin `--overwrite` (hallazgo P1 de la auditoría externa).
