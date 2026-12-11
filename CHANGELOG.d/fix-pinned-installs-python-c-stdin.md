---
version_bump: patch
section: Fixed
---

### Fixed

- `check-pinned-installs.sh` (auditoría Codex sobre bc04e00, P1): `curl … | python3 -c "exec(__import__(\"sys\").stdin.read())"` ya no se trata como `-c` literal seguro. Un `-c` (comillas simples o dobles) que ejecuta lo recibido por stdin (`exec`/`eval`/`compile`/`runpy`/`subprocess` sobre stdin, `/dev/stdin`, `open(0)`, `input()`, o el acceso oculto con `__import__`/`getattr`) da `PIPE_PYTHON`. Leer stdin como dato (`json.load(sys.stdin)`) sigue permitido. Caso del informe como fixture negativo en `tests/test-check-pinned-installs.bats`.
