---
version_bump: patch
section: Security
---

### Security

- Savia Sonora ya no instala orjson: `pickledb`, que pyloid importa al arrancar, se sustituye por un shim local sin dependencias (`projects/savia-sonora/app/vendor/pickledb-shim`) que mantiene el mismo formato en disco y guarda a través de un temporal de nombre aleatorio creado en exclusiva, sin seguir enlaces plantados en `<fichero>.tmp`. No hay versión de orjson corregida, así que se retira en vez de subirse.
- Retiradas de `docs/security/osv-baseline.json` las tres excepciones de orjson (GHSA-8w9h-qcf8-jg86, GHSA-x24x-6cph-g679 y GHSA-xx49-6mph-j9xm), que caducaban el 2026-12-25.
