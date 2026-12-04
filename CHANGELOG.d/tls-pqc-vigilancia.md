---
version_bump: minor
section: Added
---

### Added

- `tls-security-check.sh` informa del grupo de intercambio de claves TLS 1.3 (híbrido postcuántico, clásico o no determinado, con motivo) y lo añade al informe como `pqc_kex`; `--pqc-only` ejecuta solo ese paso.
- `ecosystem-watcher` revisa cada mes el grupo TLS de los endpoints propios (lista local gitignored) y sigue las versiones de rustls, aws-lc-rs y OpenSSL.
