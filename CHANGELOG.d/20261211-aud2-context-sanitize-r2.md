---
version_bump: patch
section: Fixed
---

### Fixed

- `hook-pii-gate.sh` (auditoría externa context-sanitize r2): ya no deja pasar correos de gmail, outlook o github (solo se excluyen direcciones de prueba completas), detecta teléfonos (internacionales, y nacionales con separadores 3-3-3, 3-2-2-2 o 2-3-2-2; nueve dígitos seguidos solo con contexto de teléfono, para no marcar tamaños ni ids), no marca las URL `git@github.com:` de git, revisa también los cambios de tipo de fichero (symlink a fichero), escanea también la forma normalizada (caracteres invisibles) y falla cerrado si git, un blob o el normalizador fallan (un puntero de submódulo, que no es un blob, se salta en vez de bloquear el commit); los nombres de fichero se leen con NUL. `normalize.py` ya no usa un scorer de homoglifos alternativo con otras ponderaciones: si el principal no carga, el error es bloqueante.
