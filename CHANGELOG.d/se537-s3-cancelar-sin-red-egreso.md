---
version_bump: minor
section: Added
---

### Added

- SE-537 S3 en Savia Sonora: botón «Parar trabajo» con confirmación que interrumpe el turno de la sesión de Claude por stdin sin matar el proceso (`execution-cancel-requested` → `execution-cancelled`), con un gancho para callar la voz cuando llegue S2; sin red, `session-offline` lleva la frase fija «Ahora no puedo pensar: no hay conexión con mi sesión» y no se reintenta; prueba de egreso con sesión falsa: a la sesión solo llega el texto del turno, sin audio ni rutas de audio, y ningún socket desde Sonora. Una orden hablada no cancela nada. Sin la voz y sin el criterio de caché fría.
