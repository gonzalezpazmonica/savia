---
version_bump: patch
section: Fixed
---

### Fixed

- Guard de cúpulas (OpenCode y Claude Code): con un registro válido pero sin cúpulas, escribir o editar la carpeta de concesiones con las herramientas de fichero (Write, Edit, parche) ya pregunta, igual que con cúpulas. Antes dejaba pasar una concesión que valdría en cuanto se registrase la cúpula.
- Guard de cúpulas: con registro vacío o sin registro, una herramienta que el guard no conoce (por ejemplo, una de MCP que escribe ficheros) también pregunta si su ruta toca la carpeta de concesiones, y se deniega en ejecución autónoma. Antes pasaba sin aviso.
- Guard de cúpulas (Claude Code): sin ningún fichero de registro, el hook ya no sale siempre antes de comprobar nada: si la llamada menciona `dome-grant` (el guion o su carpeta), pasa por el núcleo y pregunta si lo ejecuta o escribe. Límite conocido: el resto de llamadas sin registro sigue pasando sin análisis, porque no hay cúpulas que proteger.
