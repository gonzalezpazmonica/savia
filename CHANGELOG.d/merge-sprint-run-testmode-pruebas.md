---
version_bump: patch
section: Fixed
---

### Fixed

- Pruebas de merge-sprint: `run` con `MERGE_SPRINT_TEST_MODE=2` fusionaba contra un gh falso; las pruebas nuevas exigen que cualquier valor distinto de vacío o 0 se niegue antes de leer nada. El arreglo del guion va como parche aparte, pendiente de que la orquestadora lo aplique y migre las pruebas que hoy fusionan en modo 2.

