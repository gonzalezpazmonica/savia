---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/merge-sprint.sh`: `run` y `merge_at` se niegan a fusionar con cualquier `MERGE_SPRINT_TEST_MODE` distinto de vacío o 0 (antes, con 2, `run` fusionaba contra un gh falso). El guion ya lleva esa negativa.
- Pruebas de merge-sprint: las que ejercitan la lógica de fusión (cola, ledger, juez, equivalencia, K4/K5/K8) corren ahora sobre una copia del guion sin esas dos guardas, creada bajo el directorio temporal de cada prueba (`tests/helpers/merge-sprint-unguarded.bash`). El arnés falla en voz alta si la copia difiere del guion real en algo más que las dos guardas. Las pruebas de aislamiento del gh de prueba usan `plan` en vez de `run`, y una prueba nueva comprueba que `run` en modo de prueba se niega sin llamar a GitHub.
