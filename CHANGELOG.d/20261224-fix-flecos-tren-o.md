---
version_bump: patch
section: Fixed
---

- Registro de sesiones (SE-392): `register` después de `claim` completa el nido, la tarea y el worktree de la reserva en vez de perderlos. La rama no la rellena: solo `claim` la toma, así una sesión no puede quitársela a otra.
- Las pruebas de la memoria de Cortex (SE-576) fijan la zona horaria: la fecha esperada ya no depende de la del equipo que las ejecuta.
