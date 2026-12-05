---
version_bump: patch
section: Fixed
---

### Fixed

- SE-537 (caché fría), Savia Sonora: Whisper ya no se descarga solo al arrancar. Antes, `AppController.initialize` cargaba el modelo sin mirar la caché y faster-whisper lo bajaba de Hugging Face sin pedirlo; el modal de recuperación también empezaba la descarga al abrirse. Ahora, sin el modelo en caché no se carga ni se baja nada: la vista de conversación y el modal dicen «falta el modelo de voz», el atajo de conversación no graba ni envía nada, y la descarga empieza solo cuando la persona pulsa Descargar o la pide en Ajustes. Al terminar esa descarga, el modelo se carga sin reiniciar. Con el modelo en caché, se carga igual que antes.
