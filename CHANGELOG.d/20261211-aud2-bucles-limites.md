---
version_bump: patch
section: Fixed
---

### Fixed

- El guard de repetición de herramientas ya no deja pasar llamadas cuando no puede guardar su contador: ahora bloquea con un mensaje claro en lugar de fallar abierto. Tests nuevos de la auditoría de bucles y límites (recursión, puerta DoD, chequeo de secretos); los arreglos de los hooks correspondientes van en un parche aparte.
