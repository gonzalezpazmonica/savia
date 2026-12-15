---
version_bump: patch
section: Fixed
---

### Fixed

- heat-scheduler.sh: el nombre del fichero ya no se interpola en el código de `python -c` (inyección); se pasa por `sys.argv`. `validate`, `plan` y `conflicts` fallan cerrado (rc≠0) ante un fichero que no es JSON o no tiene la lista `slices` (hallazgos de la auditoría externa). También rechazan (rc 2) una slice cuyo `files` no sea una lista de cadenas.

