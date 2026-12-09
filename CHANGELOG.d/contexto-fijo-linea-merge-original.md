---
version_bump: patch
section: Fixed
---

### Fixed

- El contexto fijo vuelve a medir exactamente la línea base (3334 tokens) y la sección de seguridad autónoma de la regla cargada siempre vuelve a ser la medida en la evaluación SE-511: se restaura la línea `Merge:` original en `savia-core.md` y `autonomous-safety.md` en lugar de acortarla, con lo que AC-4 y AC-6 de SE-511 pasan. El detalle de la validación G2 sigue en `autonomous-safety-reference.md`.
