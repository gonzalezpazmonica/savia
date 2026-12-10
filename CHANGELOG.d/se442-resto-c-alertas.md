---
version_bump: patch
section: Fixed
---

### Fixed

- SE-442 resto c: triaje de las 43 alertas abiertas de code scanning (`docs/evidence/graduacion-s27/SE-442-alertas.md`). Seis corregidas con test: imágenes base de `docker/savia-test` y del laboratorio de pentest fijadas por digest, `claude-code` con versión exacta en la imagen de pruebas y TLS 1.2 mínimo en el test de integración. Los descartes quedan propuestos para la operadora; no se ha cerrado ninguna alerta.
