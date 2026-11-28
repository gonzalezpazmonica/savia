---
version_bump: minor
section: Changed
---

### Changed

- SE-466 S3/S4: la CI de dependencias bloquea de verdad. `scripts/osv-lockfile-audit.py --fail-on high --baseline docs/security/osv-baseline.json` sustituye los `npm audit || true`, `pip list --outdated || true` y `continue-on-error` del job `dependency-audit` de `ci.yml` y de `dependency-audit.yml`. Sale 1 ante avisos altos, críticos o sin severidad sin excepción vigente; cada excepción lleva id, motivo y caducidad, y una caducada vuelve a bloquear; red, OSV o línea base rota salen 2 (falla cerrado). Checkout sin credenciales y `contents: read`.
