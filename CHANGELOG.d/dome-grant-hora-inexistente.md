---
version_bump: patch
section: Fixed
---

### Fixed

- Guard de cúpulas (Python): una concesión con una hora local que no existe (el salto de horario de verano, p. ej. 02:30 del 29-03-2026 en Madrid) ya no se acepta como si fuera las 03:30; se ignora, igual que en el gemelo TypeScript. Un test ejecuta las mismas entradas contra los dos.
