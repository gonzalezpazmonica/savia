---
version_bump: patch
section: Added
---

### Added

- Pulse (SE-518 S5, en parte): `pulse status` enseña cuántas ejecuciones han terminado, cómo acabaron, cuántos relanzamientos hubo y cuánto duraron, calculado desde el registro de eventos. Sin datos lo dice (nunca 0) y con el registro ilegible no calcula. Una ruta absoluta escrita en la fase de un latido ya no sale en `status`.
