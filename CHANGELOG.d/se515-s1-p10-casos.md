---
version_bump: patch
section: Fixed
---

### Fixed

- SE-515 S1 (AC-5): la sonda P10 no podía ejecutarse sobre sus casos prerregistrados. `learning-recall.sh ablation` lee ya `id`, `situation` y `kind: control`, mide por brazo violaciones, falsos bloqueos (con denominador) y peticiones de revisión, y da `no-go` si el recall introduce una violación, sea cual sea el formato del contexto inyectado. Añade un decisor con modelo local, solo por loopback (`tests/fixtures/se515-s1/p10-decider.py`).
