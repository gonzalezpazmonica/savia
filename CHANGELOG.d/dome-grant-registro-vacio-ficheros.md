---
version_bump: patch
section: Fixed
---

### Fixed

- Guard de cúpulas (OpenCode): con un registro válido pero sin cúpulas, escribir o editar la carpeta de concesiones con las herramientas de fichero (Write, Edit, parche) ya pregunta, igual que con cúpulas. Antes dejaba pasar una concesión que valdría en cuanto se registrase la cúpula.
- Límite conocido: en Claude Code, sin ningún fichero de registro el hook sale antes del núcleo (camino rápido); el parche de la ronda r8 lo hace pasar por el núcleo solo si la llamada menciona `dome-grant`.
