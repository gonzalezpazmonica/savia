---
version_bump: patch
section: Fixed
---

### Fixed

- Modo de solo lectura (SE-354): la exención de consulta alcanzaba a toda la línea. Ahora cada orden se juzga por separado y lo que no se puede analizar se bloquea con su motivo. Las consultas compuestas siguen pasando y el modo `full` no cambia.
