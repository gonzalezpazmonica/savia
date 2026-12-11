---
version_bump: patch
section: Fixed
---

### Fixed

- `check-pinned-installs.sh` (auditoría Codex sobre bc04e00, P1; revisión r1): `curl … | python3 -c "exec(__import__(\"sys\").stdin.read())"` ya no se trata como `-c` literal seguro. El `-c` solo se exime con lista blanca (fail-closed): sin primitivas de ejecución, proceso, deserialización ni acceso dinámico (`exec*`, `eval`, `compile`, `runpy`, `subprocess`, `system`, `popen`, `spawn*`, `code.`, `pdb`, `pickle`, `marshal`, `__import__`, `getattr`, `vars`, `importlib`, `open`, `input`, `fileinput`, `/dev/fd/0`), con límite de palabra (las claves `["execution"]` o `["evaluated"]` ya no son falso positivo). Un literal con comillas concatenadas por el shell (`'a'stdin'b'`) deja de contar como literal. Leer la descarga como dato (`json.load(sys.stdin)`) sigue permitido. Casos s1-s8 y f1/f2 como tests independientes en `tests/test-check-pinned-installs.bats`.
