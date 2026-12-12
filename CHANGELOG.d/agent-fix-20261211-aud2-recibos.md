---
version_bump: patch
section: Fixed
---

### Fixed

- Verificador de recibos de aprobación (scripts/approval-receipt.py): la CLI ya no acepta un `--ahora` que se aparte más de 5 minutos del reloj local, así que nadie puede retroceder la fecha para dar por buena una aprobación caducada. Además, un `estado.json` del libro que sea JSON válido pero no un objeto (`[]`, `null`…) se rechaza como libro corrupto en vez de borrar en silencio el suelo monótono. La cota de `--ahora` vive ahora en `ahora_acotado` y la comparte `scripts/merge-sprint-policy.py` (`plan`, `request` y `verify`), que es la ruta real de las fusiones.
