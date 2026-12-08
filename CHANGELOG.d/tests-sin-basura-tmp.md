---
version_bump: patch
section: Fixed
---

### Fixed

- Las suites del guard de cúpulas (Python y bun) ya no dejan directorios dome-guard-* en el temporal cuando una señal las corta a mitad: todo cuelga de una raíz por ejecución que se borra al salir. Antes, cada ejecución cortada dejaba hasta ~500 workspaces y el 2026-11-29 agotaron los inodos de /tmp. Lo comprueba tests/python/test_dome_guard_tmp_leaks.py
- Otras nueve suites (tres bats y seis TS) dejaban temporales en cada ejecución completa (hasta 45 por suite): ahora los crean bajo BATS_TEST_TMPDIR o los borran al acabar. Lo comprueba tests/python/test_suites_no_tmp_leaks.py
- La suite Python del guard de cúpulas ya no se traga SIGTERM: antes unittest capturaba la salida y seguía con los casos restantes, de modo que `timeout` no la paraba; ahora limpia y muere de la señal. Los tests de basura de las suites TS fallan en vez de saltar si falta bun y SAVIA_REQUIRE_TS=1 (tests/python/test_tmp_leaks_require_ts.py)
