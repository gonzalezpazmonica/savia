---
version_bump: patch
section: Security
---

### Security

- La excepción OSV de orjson en Sonora (`projects/savia-sonora/app/uv.lock`, avisos GHSA-8w9h-qcf8-jg86, GHSA-x24x-6cph-g679 y GHSA-xx49-6mph-j9xm) pasa a caducar el 2026-12-25 en vez del 2026-12-18. Lo decidió la operadora el 2026-12-17 para que el vaciado de PR no se pare. La vía de cierre sigue siendo un shim de pickledb que permita subir orjson.
