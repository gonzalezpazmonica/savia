---
version_bump: minor
section: Added
---

### Added

- SE-510 S3 (AC-9, parte offline): `scripts/ablation_kernel.py shadow` compara, con la misma entrada, los hooks PreToolUse sueltos y el despachador; clasifica cada discrepancia como esperada-exit1 o inesperada e inventaría los hooks que salen 1. El despachador sigue sin registrar.
