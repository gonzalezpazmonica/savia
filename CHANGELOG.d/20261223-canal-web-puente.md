---
version_bump: patch
section: Fixed
---

### Fixed

- Savia Web muestra el nombre de las herramientas que usa el asistente (leía `toolName` y el puente manda `tool`, así que salían como «unknown»).
- Savia Web mira el estado HTTP de `/chat`: un rechazo del puente se ve como error en el chat en lugar de dejarlo sin respuesta. Deja de pedir el modo interactivo, que el puente no sirve.

### Added

- Propuesta SE-575 (PROPOSED): contrato único de eventos entre el puente y sus pantallas.
