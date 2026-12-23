---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/always-on-runner.sh`: un detector que falla, o que devuelve una salida vacía o ilegible, ya no se registra como pasada limpia; suma un fallo, no reinicia el contador y el guion sale con código distinto de 0.
