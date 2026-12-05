---
version_bump: patch
section: Fixed
---

### Fixed

- L2: `ast-comprehend-hook.sh` ya no mete el JSON de la llamada, el patrón ni las coincidencias de ACM dentro del texto de `python3 -c`; los programas son constantes y los datos van por stdin y argv. Un patrón con `'''` o `'); __import__('os').system(…)` ya no ejecuta código y sale entero en el contexto
- L3: `blast-radius-hook.sh` pasa la raíz y la ruta a `bash -c '…"$1"…"$2"…' _` en vez de interpolarlas; un fichero llamado `x'$(touch centinela)'.py` ya no ejecuta nada y da el mismo aviso que un nombre normal
- Test `tests/test-hooks-ast-blast-argv.bats` con centinela, repo temporal y comparación de forma de la salida
