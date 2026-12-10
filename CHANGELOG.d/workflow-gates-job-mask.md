---
version_bump: patch
section: Fixed
---

### Fixed

- SE-468 AC5: el detector de vacuidad de gates de workflow ya detecta `continue-on-error` o `if: false` a nivel de job (el fallo del paso decisivo se ignoraría) y no da por ejercitado un comprobador que un `.bats` solo menciona en un comentario
