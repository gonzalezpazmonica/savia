---
version_bump: minor
section: Removed
---

### Removed

- Savia Web y Savia Mobile ya no tienen botones para permitir o denegar permisos: se aprueba solo en Savia Space. El puente retira el modo interactivo y `POST /chat/permission`, que no tenían otro consumidor.

### Added

- Si a Web o Mobile les llega un evento de permiso, avisan de que hay que aprobarlo en Savia Space.
