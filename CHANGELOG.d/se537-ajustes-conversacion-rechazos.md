---
version_bump: patch
section: Fixed
---

### Fixed

- SE-537, Savia Sonora: Ajustes ya no guarda una conversación que no funcionaría. Encender la conversación con un atajo que choca con un atajo de dictado encendido (o encender ese atajo de dictado) se rechaza antes de escribir nada; antes el interruptor se veía encendido y el atajo no hacía nada. El directorio de Savia tiene que ser una ruta absoluta a una carpeta que exista y tenga `.claude/`; vacío lo borra. El motivo del rechazo llega a la ventana en lugar de «Failed to save settings».
- SE-537, Savia Sonora: el bloque «Conversación con Savia» de Ajustes pasa por `i18n.ts` (español por defecto, inglés si el idioma es inglés).
