---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lib/merge_path_guard.py`: la detección de `gh pr [-opciones] merge` en texto plano (shell que lee de stdin) usaba cuantificadores anidados con retroceso exponencial (CodeQL `py/redos`). Ahora es un recorrido por palabras en tiempo lineal con los mismos bloqueos; entrada patológica de 50 000 caracteres resuelta en menos de 100 ms.
