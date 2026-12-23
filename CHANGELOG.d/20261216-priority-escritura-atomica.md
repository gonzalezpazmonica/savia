---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/priority/backfill-specs.py` (TDD cruzado de Codex, P1): `safe_write` truncaba el destino antes de escribir, así que un fallo a mitad (límite de tamaño, disco lleno) dejaba la spec con metadatos parciales. Ahora escribe en un temporal del mismo directorio y hace rename atómico; si falla, borra el temporal y el destino queda intacto. Sigue sin seguir symlinks.
