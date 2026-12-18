---
version_bump: patch
section: Fixed
---

### Fixed

- Compactación y poda de memoria: cierra la auditoría externa del 2026-12-11 (3 P1, 5 P2).
  - `context-rotation.sh daily`: si la copia de `session-hot.md` falla o no coincide, no se trunca el origen y sale con error.
  - `memory-prune.sh`: rechaza (código 2) un tombstone que sea el mismo fichero que el almacén, incluidos enlaces simbólicos y duros; aborta si falla el decaimiento o el clasificador; una línea JSON que no es objeto se conserva.
  - `memory-prune.sh` y `memory-decay.py` reescriben el almacén de forma atómica (temporal en el mismo directorio, fsync, `os.replace`); el tombstone se escribe antes.
  - La poda protege por tipo (`feedback`, `decision`, `correction`) y por `origin: owner`, además de lo que ya protegía. Una entrada sin tipo ni origen sigue podándose por confianza y edad, como antes.
  - `context-rotation.sh monthly` y `weekly` no archivan decisiones, correcciones, fijadas ni de origen `owner`.
  - `memory-consolidate.py`: «split» ya no marca una decisión real como entrada de prueba.
  - `savia-index.sh compact` compacta de verdad (deja la última versión de cada clave e informa de lo eliminado); un índice inexistente devuelve error. El comando `/index-compact` pasa ahora el repositorio.
  - La reescritura atómica conserva el modo del almacén: uno protegido con 0600 no pasa a 0664.
  - Tests: `tests/test-compactacion-memoria-aud2.bats` (25 casos; 20 fallaban antes del arreglo).
