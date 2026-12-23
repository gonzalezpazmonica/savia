---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/always-on-runner.sh`: un detector que falla, o que devuelve una salida vacía o ilegible, ya no se registra como pasada limpia; suma un fallo, no reinicia el contador y el guion sale con código distinto de 0.
- `scripts/always-on-runner.sh`: un fallo ya no borra la hora de la última alerta, así que la pasada siguiente respeta el periodo de enfriamiento.
- `scripts/always-on/detectors/memory-consolidation.sh`: con varias líneas de última consolidación usa la fecha más reciente; antes emitía JSON inválido.
