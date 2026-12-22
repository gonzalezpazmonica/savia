---
version_bump: patch
section: Fixed
---

### Fixed

- `tests/test-surrogate.bats` se ejecuta entera en CI: `numpy`, `scipy` y `scikit-learn` entran con versión y hash en `.github/requirements/ci-pytest.lock.txt`, así que la suite deja de saltar en el runner.
- `scripts/cross-turn-correlation/track.py`: los errores de confinamiento ya no vuelcan rutas tomadas del entorno ni la raíz del repositorio (alerta CodeQL `py/clear-text-logging-sensitive-data`).
