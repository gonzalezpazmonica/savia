---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/a2a-server.py`: el servidor rechaza, sin procesar el cuerpo, las peticiones sin `Content-Length`, con él repetido, negativo o no numérico, o con más de 1 MiB. Cada conexión tiene 10 segundos para enviar la petición entera (variable `A2A_READ_TIMEOUT`), así una conexión lenta ya no lo bloquea indefinidamente.
- El test de arranque del servidor (`S5-T06`) comprueba ahora una respuesta real y falla si el servidor no arranca; antes pasaba siempre.
