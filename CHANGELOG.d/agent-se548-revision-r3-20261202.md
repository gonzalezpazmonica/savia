---
version_bump: patch
section: Fixed
---

### Fixed

- SE-548 (aprobar contratos de Yema por PR) corrige la revisión r3: una fusión deja de contar como pendiente si fue aplicada, descartada (recibo terminal firmado, solo por causa permanente) o caducó por `ventana_horas`, con `merge_sha_base` como punto de arranque (N21, N22), así la vía no se cuelga; `prefijos_privados` admite solo marcadores y no publica rutas; se retira la promesa de invalidar el contrato al cambiar el estado privado; D6 define «activo» como `puerta.activo()` y cubre el estado tras encender la vía (reaprobar el contrato activo); el fetch va antes del paso 0; `cuenta_aprobadora` pertenece literalmente a `aprobadoras`. Test bats `test-se548-spec-contrato-r3.bats` con once comprobaciones que fallan contra la spec anterior.
