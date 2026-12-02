---
version_bump: patch
section: Fixed
---

### Fixed

- SE-548 (aprobar contratos de Yema por PR) corrige la revisión r1: decide cómo viajan las rutas privadas de C-0009/C-0010 (OQ-3 bloqueante), exige `cuenta_agentes` distinta y una precondición de habilitación (AC-11), añade `--huella`, el paso 0 `errores()`, la materialización del contrato, el caso N18 y una PR por contrato, y retira datos personales de la spec pública. Test bats `test-se548-spec-contrato.bats` con diez comprobaciones que fallan contra la spec anterior.
