---
version_bump: patch
section: Fixed
---

### Fixed

- Las suites del guard de cúpulas (Python y bun) ya no dejan directorios dome-guard-* en el temporal cuando una señal las corta a mitad: todo cuelga de una raíz por ejecución que se borra al salir. Antes, cada ejecución cortada dejaba hasta ~500 workspaces y el 2026-11-29 agotaron los inodos de /tmp. Lo comprueba tests/python/test_dome_guard_tmp_leaks.py
