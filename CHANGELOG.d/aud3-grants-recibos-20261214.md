---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de grants y recibos (2026-12-14): el doble opt-in ya no tiene excepción de pruebas en el ejecutable (`SAVIA_TESTING` y `BATS_TEST_NAME` no acreditan nada); un grant de autonomía solo vale con `source=express-request` y con perfil activo identificable; `consume` y `revoke` van bajo un cerrojo común, `revoke` falla si no pudo retirar el grant, y el directorio y los ficheros de grants no siguen enlaces simbólicos y se publican de forma atómica.
- Libro de recibos: un historial ausente tras haber consumido, truncado o con forma incorrecta ya no cuenta como vacío (R2.8); la hora se toma dentro del cerrojo; toda verificación correcta sube el suelo monótono; y cada commit de la cadena valida ruta y artefacto, no solo el pedido.
- Delegaciones de merge-sprint: una revocación solo invalida la delegación cuyo id identifica.
- Concesión diaria de cúpula: en la hora repetida del cambio horario el guion ya no escribe una concesión que el guard rechaza por pasar de 16 h; recorta la caducidad según lo que el guard va a leer.
