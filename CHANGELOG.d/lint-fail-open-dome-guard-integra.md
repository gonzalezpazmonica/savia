---
version_bump: patch
section: Fixed
---

### Fixed

- `dome_guard.py`: la búsqueda de concesiones asigna `[]` explícito si falla (sigue fallando cerrado) en vez de `except … pass`, que el lint fail-open marcaba como FO4; test de que un fallo de lectura de concesiones mantiene el `ask`. La lista base fail-open encoge dos entradas obsoletas.
