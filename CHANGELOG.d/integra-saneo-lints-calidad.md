---
version_bump: patch
section: Fixed
---

### Fixed

- Los lints nuevos de aritmética sin entero, dato en programa, guardas que fallan abiertas y rutas fijas en `/tmp` encontraban casos en código que llegó a main después de congelar sus listas base. Se arregla el código en vez de ampliar las listas: `validate-ci-local.sh` ya no recurre a `/tmp/ci-$$` cuando `mktemp -d` falla, sino que sale con error; `resolve-pr-conflicts.sh` valida como enteros los números de línea del CHANGELOG y, si el CHANGELOG de main no tiene ninguna cabecera de versión, aborta el merge con salida 3 en lugar de calcular con un valor vacío; `primer-arranque-mac.sh` valida como enteros los recuentos de entradas y salidas de audio; `gates-basura-sweep.sh` solo ignora errores de JSON al leer la salida de un hook, no cualquier excepción. Se quitan de las listas base las entradas que ya no casan. La única entrada añadida es `bash -c "$cmd"` en `gates-basura-sweep.sh`: ejecuta a propósito la orden del hook leída de settings.json (es código, no un dato). Tests en `tests/test-resolve-pr-conflicts.bats` y `tests/test-validate-ci-fresh.bats`.
- `data-sovereignty-gate.sh` (revisión Codex F10, P1): si `sovereignty-classify.sh` devolvía salida vacía o JSON inválido, la capa 2 se saltaba la decisión y el gate terminaba con `exit 0` (fail-open). Ahora bloquea con `classifier_invalid_output`. Cuatro tests nuevos del clasificador en `tests/test-data-sovereignty-gate-failclosed.bats` (3 rojos antes, verdes después).
