---
version_bump: patch
section: Fixed
---

### Fixed

- Banco de hooks de SE-510 (`scripts/hook-dispatch-bench.sh`, #1705): en modo paralelo, cada hook colgado tenía su propio plazo de 30 s contado desde que el banco empezaba a esperarlo, no desde que arrancó. Con dos hooks que no terminaban, la vuelta tardaba 60 s en vez de 30. Ahora todos los hooks de la vuelta comparten un plazo que empieza al lanzarlos. La auditoría de mutación de la PR añade `tests/bats/test-se510-banco-mutantes.bats` (17 tests): con las dos suites mueren los 31 mutantes, frente a 11 con la suite original. El informe está en `docs/evidence/mutacion/pr1705-se510-banco.md`. El presupuesto y sus cifras no cambian.
