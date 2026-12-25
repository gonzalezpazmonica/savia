---
version_bump: patch
section: Security
---

### Security

- El control de llamadas repetidas guarda una huella con clave local en lugar de los argumentos, su mensaje de bloqueo ya no los cita, y su estado y el registro de `savia-gates` quedan accesibles solo para su propietaria (0700 y 0600).
- Los estados antiguos de otras sesiones se convierten a huella, sin borrarlos, cuando el control escribe en el mismo directorio y llevan al menos una hora sin cambios (o la ventana configurada, si es mayor).
- El veredicto solo cambia en dos casos, y en ambos el control frena antes que hasta ahora, nunca después: cuando dos llamadas no se pueden comparar (no hay clave utilizable o ha cambiado entre ellas), una llamada de la misma herramienta cuenta como repetida aunque sus argumentos sean otros; y en modo bloqueante, si el directorio de estado o su bloqueo son un enlace, o el directorio no se puede listar o dejar privado, la llamada se bloquea.
