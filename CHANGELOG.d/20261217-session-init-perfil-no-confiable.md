---
version_bump: patch
section: Fixed
---

### Fixed

- `session-init.sh`: nombre e idioma del perfil activo ya no entran al contexto del modelo como texto libre (auditoría independiente aud14, P2 bloqueante). El nombre debe tener forma de nombre propio (letras, espacios, guion, apóstrofe; hasta 40 caracteres y 4 palabras) o se usa el slug; el idioma solo admite códigos tipo `es` o `es-ES`. Tests en `tests/test-session-init-escape.bats`.
