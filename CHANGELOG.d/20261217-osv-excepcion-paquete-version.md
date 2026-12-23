---
version_bump: patch
section: Fixed
---

### Fixed

- Gate OSV (`scripts/osv-lockfile-audit.py`): una excepción de la línea base ya no cubre un aviso solo por su id y lockfile. Ahora exige `ecosystem`, `package` y `version` (cadena o lista) y solo cubre el aviso si todos los paquetes afectados coinciden; otra versión u otro paquete vuelve a bloquear, y `load_baseline` rechaza una excepción sin esa identidad (los ids `unpinned:` quedan exentos). `docs/security/osv-baseline.json` se completa con la identidad de cada excepción. Tests independientes de Codex en `tests/test_osv_excepcion_codex.py` (7 casos).
