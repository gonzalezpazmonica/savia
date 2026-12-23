---
version_bump: patch
section: Added
---

### Added

- SE-470 S2: `scripts/trace-tamper-scan.py` indica en cada hallazgo qué pasó con la llamada (`outcome`: ok, blocked, error, unknown) y suma `findings_by_outcome`, para no contar como evento confirmado un intento que un hook paró. El veredicto SE-453 no cambia: un intento parado sigue siendo `findings`.
