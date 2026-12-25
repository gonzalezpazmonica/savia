---
version_bump: patch
section: Security
---

### Security

- El control de llamadas repetidas guarda una huella con clave local en lugar de los argumentos, su mensaje de bloqueo ya no los cita, y su estado y el registro de `savia-gates` quedan accesibles solo para su propietaria (0700 y 0600). Los veredictos no cambian.
