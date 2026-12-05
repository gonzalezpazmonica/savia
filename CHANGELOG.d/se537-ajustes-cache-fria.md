---
version_bump: patch
section: Fixed
---

### Fixed

- SE-537 (caché fría), Savia Sonora: cambiar el dispositivo o el modelo en Ajustes ya no descarga Whisper sin pedirlo. Antes, `update_settings` recargaba el modelo sin mirar la caché y faster-whisper lo bajaba de Hugging Face; ahora, si el modelo no está en caché, no se carga nada y sale «falta el modelo de voz». Y al elegir en Ajustes un modelo que sí está en caché, la conversación se desbloquea sin reiniciar (antes seguía diciendo «falta el modelo de voz»). En Ajustes, pulsar el modelo activo cuando falta abre su descarga, que es lo que el aviso pide.
