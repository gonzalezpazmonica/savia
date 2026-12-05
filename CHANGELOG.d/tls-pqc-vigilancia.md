---
version_bump: minor
section: Added
---

### Added

- `tls-security-check.sh` informa del grupo de intercambio de claves TLS 1.3 (híbrido postcuántico, clásico o no determinado, con motivo) y lo añade al informe como `pqc_kex`; `--pqc-only` ejecuta solo ese paso.
- `ecosystem-watcher` sigue cada mes las versiones de rustls, aws-lc-rs y OpenSSL; el grupo TLS de los endpoints propios (lista local gitignored) solo se comprueba al ejecutar el guion a mano en local (en CI no aplica y no hay automatización local). Un puerto fuera de 1-65535 se omite, un fallo del comprobador cuenta como fallo y el paso PQC tiene límite de tiempo propio (`PQC_TIMEOUT`, 15 s) sin depender de `timeout`.
