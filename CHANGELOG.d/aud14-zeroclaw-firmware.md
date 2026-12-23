---
version_bump: patch
section: Fixed
---

### Fixed

- ZeroClaw firmware: el servidor WiFi lee las peticiones sin bloquear el bucle principal, con plazo total, tope de tamaño y de conexiones incompletas; `deploy_config()` ya no escribe la contraseña WiFi ni el token en el `config.json` versionado (auditoría 14)
