---
version_bump: minor
section: Added
---

### Added

- SE-508: lo que el guard de efectos rechaza sin nadie delante (un merge por MCP, una web fuera de tu lista, una escritura por un conector) aparece ahora en los pendientes de la mañana de Pulse. `pulse latido` y `pulse deliver` leen el registro de decisiones de la copia principal y sus worktrees; si no se puede leer, lo dicen en vez de callar. El aviso no lanza una notificación del sistema: se lee en `pulse inbox`. Una línea rara del registro no impide entregar los demás avisos.
