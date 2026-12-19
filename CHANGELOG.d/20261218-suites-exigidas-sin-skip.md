---
version_bump: patch
section: Fixed
---

### Fixed

- `tests/test-masked-digestion.bats` arranca su propio daemon Shield aislado (HOME, proyecto y puerto propios, mapa de máscaras fijo) y ya no salta sin daemon ni sin modelo NER; `tests/structure/test-mock-env.bats` pierde dos skips por `CI` que no tenían causa. Ambas suites corren con 0 skips, así que la regla «una suite exigida que salta es fallo» deja de tumbar BATS Hook Tests en las integradoras que las tocan.
