---
version_bump: patch
section: Added
---

### Added

- SE-537 (guardar la conversación), Savia Sonora: cada conversación con Savia se guarda en local en `~/.savia/transcriptor/conversaciones/AAAA-MM-DD-HH-MM/`, con `conversacion.md` (lo que dice la persona y lo que responde Savia) y `meta.json`, con el mismo trato N3 que las reuniones (carpetas 0700, ficheros 0600). El audio solo se guarda si la persona activa «Guardar el audio de las conversaciones» en Ajustes; viene apagado. Nada de lo guardado se envía a la sesión de Claude.
- SE-537 (caché fría), Savia Sonora: Whisper sigue el mismo patrón que Kokoro. Un modelo a medio bajar ya no cuenta como en caché, y la conversación lo carga sin red (`local_files_only`), así que nunca baja lo que falte. Si a Kokoro le faltan los pesos o se rompe, la vista de conversación lo dice («falta el modelo de voz» o «no tengo voz») y el texto sigue apareciendo; antes ese aviso solo lo veía la cara.
