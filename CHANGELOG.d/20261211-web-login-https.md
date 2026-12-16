---
version_bump: patch
section: Fixed
---

### Fixed

- savia-web: el formulario de acceso ya no envía el token maestro por `http://` a un Bridge remoto (hallazgo P1 de la auditoría externa sobre `bc04e00`). `isTransportAllowed` exige `https://` salvo loopback (127.0.0.0/8, `::1`, `localhost`) y `connect()` se niega antes de la primera petición, con un aviso en el formulario. Tests nuevos del componente y de la función.
