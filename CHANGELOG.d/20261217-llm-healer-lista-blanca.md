---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lib/llm-healer.sh` ya no ejecuta como código el texto que devuelve el LLM. Antes se rechazaban solo intérpretes por nombre (lista negra) y `nohup bash -s`, `stdbuf bash`, `awk system()`, `sed e` o un bucle con `eval` la esquivaban. Ahora el runner debe usar solo herramientas de datos conocidas (`cat`, `grep`, `read`, `wc`, `jq`, `case`…); cualquier otra cosa, sustituciones `$(…)`, operadores aritméticos de `[[` o un runner que no se pueda analizar se rechaza con código 2. Tests: 26, 27 y 29 de `tests/structure/test-llm-healer.bats` (rojos antes, verdes después; el 28 vigila que los runners de datos sigan pasando).
