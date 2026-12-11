---
version_bump: patch
section: Fixed
---

### Fixed

- El audit OSV vuelve a pasar en main: `orjson 3.11.9` de Sonora (tres avisos sin versión corregida upstream; la 3.13.0 tampoco la tiene y suma uno más) queda exceptuado hasta el 2026-12-18, por decisión de la operadora del 2026-12-11, mientras se sustituye `pickledb`.
  - Las excepciones de `docs/security/osv-baseline.json` admiten un campo opcional `lockfile`: solo cubren el aviso si aparece únicamente en ese lockfile. Las tres de orjson valen solo para `projects/savia-sonora/app/uv.lock`; el mismo aviso en otro lockfile sigue bloqueando.
  - Tests nuevos en `tests/test_osv_lockfile_gate.py`: ámbito, aviso repetido en un segundo lockfile, `lockfile` inválido y caducidad (el 2026-12-19 vuelve a bloquear).
