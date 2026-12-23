---
version_bump: patch
section: Fixed
---

### Fixed

- Savia Flow ya no deja escribir fuera de su espacio de trabajo: un nombre de sprint o de proyecto con `../` o un enlace simbólico hacia fuera se rechaza antes de crear nada.
- Crear dos PBI seguidos con el flujo antiguo ya no pisa el primero: el número se reserva bajo bloqueo, cuenta también los PBI archivados (un ID archivado no se reutiliza) y el alta no sobrescribe un fichero existente; `done` tampoco pisa un archivado con el mismo nombre.
- `assign`, `move` y `board` del flujo antiguo vuelven a funcionar: antes siempre decían «no encontrada» o tablero vacío, y `move` ni siquiera llegaba a su propia función.
- `move … done` ahora mueve el PBI a `backlog/archive/` en un solo commit: antes dejaba también el original en `backlog/` con el estado anterior.
- Pruebas nuevas para todos esos caminos, que antes no se ejercitaban.
