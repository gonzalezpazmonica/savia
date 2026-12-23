---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/a2a-server.py`: el servidor rechaza las peticiones sin `Content-Length`, con él repetido, negativo o no numérico, o con más de 1 MiB. El rechazo se decide sin leer el cuerpo, que nunca se guarda ni se procesa; después de responder, el servidor lee y tira lo que aún llegue, para que el cliente vea el rechazo (hasta 1 segundo de silencio y siempre dentro del plazo). Cada conexión tiene 10 segundos para enviar la petición entera (variable `A2A_READ_TIMEOUT`), así una conexión lenta ya no lo bloquea indefinidamente. Si el plazo vence con la petición a medias, responde 408.
- El test de arranque del servidor (`S5-T06`) comprueba ahora una respuesta real y falla si el servidor no arranca; antes pasaba siempre.
