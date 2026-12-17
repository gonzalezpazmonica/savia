---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lib/llm-healer.sh` ya no ejecuta como código el texto que devuelve el LLM. Antes se rechazaban solo intérpretes por nombre (lista negra) y `nohup bash -s`, `stdbuf bash`, `awk system()`, `sed e` o un bucle con `eval` la esquivaban. Ahora cada palabra de comando del runner debe estar en una lista blanca de herramientas de datos (`cat`, `grep`, `read`, `wc`, `jq`, `test`, `[`, `[[`, `case`…); un comando fuera de la lista, sustituciones `$(…)`, operadores aritméticos (`-eq`…), los flags `-v` y `-R` de `test`/`[`/`[[` (evalúan el operando como subíndice aritmético y ejecutan `$(…)`) o un runner que no se pueda analizar se rechazan con código 2. Para cerrar la clase de contextos donde bash evalúa el valor de una variable como expresión aritmética (y ejecuta el `$(…)` de un subíndice), solo se admite la expansión simple `${nombre}`: `${x:a:b}`, `${a[x]}`, `${!x}`, `${#a[x]}` se rechazan, igual que `read` con un nombre expandido (`read "$l"`) y `(( ))`. No se afirma que «cualquier otra cosa» se rechace: la lista blanca acota los comandos, no todas las formas de sintaxis del shell. Tests: 26, 27, 29 y 30 de `tests/structure/test-llm-healer.bats` (rojos antes, verdes después; el 30 mide que el fichero marcador no se crea, no solo el rc; el 28 vigila que los runners de datos sigan pasando).

Riesgo residual: `cat > f` y `uniq in out` están en la lista y escriben texto del LLM en ficheros. Es escritura, no ejecución, pero un runner con esas formas puede sobrescribir ficheros con contenido del LLM; quien lo configure debe usar rutas que no sean ejecutables ni de configuración. El área auditada era `llm-healer.sh`; el instalador no se tocó.
