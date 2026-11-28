---
version_bump: patch
section: Changed
---

### Changed

- Planificación: SE-544 (PROPOSED) cierra la suplantación entre agentes del bus de mensajes (firma ed25519 por identidad, verificación al leer, `parent` y `steer` solo del padre registrado) y la sustitución del servidor de las cúpulas desde un `dist/` escribible (instalación fuera del workspace, arranque verificado y recompilación comparada con `origin/main`). Solo spec, sin código.
- SE-544, revisión r1: un trabajador aislado entrega por un outbox propio que recoge `collect` fuera del aislamiento (AC-18), una identidad duplicada en el registro queda invalidada y en cuarentena, la spec lista los tests que S2 reescribe, una instalación sin lanzador aislante cae en modo solo detección y lo informa `verify`, `human_surface_exempt` con motivo y rutas reales en D5. Test de contrato en `tests/structure/test-se544-spec-contrato.bats`.
