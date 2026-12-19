---
version_bump: patch
section: Fixed
---

### Fixed

- El daemon del Shield comprueba que una ruta queda dentro del workspace con `realpath` y un prefijo que termina en separador, en lugar de `commonpath`. Protege igual, también frente a carpetas hermanas como `<workspace>-evil`, y CodeQL ya la reconoce como saneada: cierra la alerta #133 (py/path-injection) que bloqueaba la PR #1672.
