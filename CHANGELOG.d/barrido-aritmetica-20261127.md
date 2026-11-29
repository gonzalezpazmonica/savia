---
version_bump: patch
section: Fixed
---

### Fixed

- Seguridad: `confidence-calibrate.sh` y `contract-pin.sh` ya no evalúan como aritmética un valor leído de fichero sin comprobar que es entero; `HOME[$(orden)]` en el log de confianza o en el catálogo de digests ejecutaba la orden. Informe del barrido por clase en `docs/evidence/barridos/20261127-barrido-aritmetica.md`.
