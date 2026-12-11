---
version_bump: patch
section: Fixed
---

Los trabajadores paralelos de specs ya no dejan su fichero de proceso activo dentro del árbol de trabajo: se guarda en el directorio git del worktree, así no acaba commiteado en la rama del agente ni ensucia el worktree al salir. El limpiador de worktrees lo lee de ahí y, si el sistema no tiene tabla de procesos (macOS sin /proc), se niega a borrar nada en vez de borrar a ciegas. Se cubre además con test que un worktree con un sandbox de base de datos no ejecutable no hereda la URL de la base compartida.
