---
version_bump: patch
section: Fixed
---

### Fixed

- SE-548 (aprobar contratos de Yema por PR) corrige la revisión r2: la parametrización de rutas valida `errores()` sobre la forma resuelta y guarda `huella_vista` y `huella` resuelta en el recibo (`vigente()` compara con la resuelta); el paso 0 rechaza rutas privadas literales por prefijos (N19, N20); D7 deja de prometer «reactivar»; la aprobación anterior pendiente entra en D3.10 con su mecanismo; la materialización arranca en `en_revision` y archiva la versión previa; N2 separa lo mecánico y AC-11 pasa a lista de habilitación de la operadora. Test bats `test-se548-spec-contrato-r2.bats` con diez comprobaciones que fallan contra la spec anterior.
