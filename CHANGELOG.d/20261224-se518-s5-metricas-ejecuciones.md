---
version_bump: patch
section: Added
---

### Added

- Pulse (SE-518 S5, en parte): `pulse status` enseña cuántas ejecuciones han terminado, cómo acabaron, cuántos relanzamientos hubo y cuánto duraron, calculado desde el registro de eventos. Sin datos lo dice (nunca 0) y con el registro ilegible no calcula. En `status`, la fase de un latido se oculta desde la primera ruta absoluta posible (con los límites que declara `projects/pulse/CLAUDE.md`) y los enlaces de las peticiones pendientes quedan solo en `pulse inbox`.
