---
version_bump: patch
section: Fixed
---

### Fixed

- SE-548 (contratos de Yema) se reescribe como extensión de SE-488 (aprobaciones por fusión de PR): reutiliza su verificador, su formato `aprobacion/1` de tipo `yema-contrato` y su libro de consumidos, y conserva solo lo propio de Yema (huella completa del contrato, `sustituye` atómico, `puerta.activo()` y C-0009 frente a C-0010). Retira la verificación por API, el repo público de contratos, el recibo propio, la cola de pendientes y la orden `aprobar-pr`, y anota cada contradicción. Cierra los P1 de la ronda r2: las precondiciones de Yema van antes de consumir el recibo, así un orden erróneo o una huella errónea no gastan la aprobación. Un solo test estructural, `test-se548-spec-contrato.bats`, sustituye a los de r1-r3.
