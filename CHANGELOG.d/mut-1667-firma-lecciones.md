---
version_bump: patch
section: Changed
---

### Changed

- SE-497 S0: auditoría de mutación de la firma humana de lecciones (#1667). Suite `tests/test-se497-s0-mutantes.bats` (certificada por el auditor de tests), aplicador reproducible de los 21 mutantes en `tests/mutacion/pr1667-mutantes.py` y detector de `sed` con variables que tokeniza la orden en vez de buscar un patrón.
