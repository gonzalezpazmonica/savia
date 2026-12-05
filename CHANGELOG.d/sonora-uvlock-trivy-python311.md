---
version_bump: patch
section: Fixed
---

### Fixed

- Savia Sonora: Trivy encontraba 60 avisos (pillow 12.3.0 con críticos, filelock 4.1.0) en la rama Python 3.10 del `uv.lock` que `pip-audit` no veía; los arreglos exigen Python 3.11 o superior, así que `requires-python` pasa a `>=3.11` y el lock se re-resuelve (pillow 13.0.0, filelock 4.3.3); Trivy da 0 avisos y la suite de Sonora pasa
