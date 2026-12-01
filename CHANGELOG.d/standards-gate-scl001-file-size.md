---
version_bump: patch
section: Fixed
---

### Fixed

- Standards Compliance Gate en rojo en main desde la #1675: `scl-001-learning-loop.md` pasó a 157 líneas, por encima del tope de 150 del check `file-size`, y toda PR que se ponía al día heredaba el fallo. Las órdenes de uso pasan a `scl-001-learning-loop-uso.md` y la regla queda en 136 líneas, sin añadir excepciones al gate. Test: `tests/test-standards-gate-file-size-repo.bats`.
