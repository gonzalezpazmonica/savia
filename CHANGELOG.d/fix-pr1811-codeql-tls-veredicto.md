---
version_bump: patch
section: Fixed
---

### Fixed

- El servidor HTTPS de la comprobación de navegación con Chromium fija TLS 1.2 como versión mínima (alerta CodeQL `py/insecure-protocol`).
- El runner escalonado de tribunales da VETO si el veredicto de un juez no trae `veto` booleano y `confidence` numérica; antes un veredicto incompleto contaba como PASS.
- La guarda de navegación registra un `abort` que falla y, si no puede vaciar una página servida desde una IP no pública, la cierra; antes ambos fallos se ignoraban.
