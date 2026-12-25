---
version_bump: minor
section: Changed
---

### Changed

- Modo de solo lectura (SE-354): pasa de bloquear una lista de órdenes a **permitir solo una lista corta de consultas** (ficheros y texto, consultas de `git` y de `gh`). Orden u opción desconocida, sustituciones, variables, envoltorios, intérpretes, redirecciones a fichero y líneas que no se pueden analizar se bloquean con un mensaje que dice qué parte no vale y qué usar. Antes pasaban, por ejemplo, `git fetch`, `python3 -c`, `awk` o `bash script.sh`; ya no. El modo `full` no cambia.
- También se bloquean `((`, los comodines o `$HOME`/`$PWD` sin comillas en `uniq`, `date`, `git reflog` y `git -C`, y `tree` con `-L`, `-I` o `-P` agrupadas: cada una permitía escribir o ejecutar.
- También se bloquean los números pegados a una redirección que no sean un descriptor de una a tres cifras, y el número delante de `&>` se juzga como argumento de la orden.
- Ampliar la lista: entrada en `scripts/lib/readonly_command_judge.py`, pruebas y PR. No hay variable de entorno que la amplíe.
- Un solo juez: se retira del hook el filtro por líneas, que rechazaba consultas de la lista (`git merge-base`, `git stash list/show`, `gh pr view 12 2>/dev/null | head`, un `>` entre comillas). Si el juez falta, falla, está vacío o cortado, o tarda de más, el hook bloquea: no le basta con que salga sin error, exige que escriba el testigo `CONSULTA`.
- El hook bloquea también `NotebookEdit`. El registro de `.claude/settings.json` (`Edit|Write|Bash`) aún no le envía esa herramienta, así que en una sesión de Claude Code el bloqueo no actúa hasta ampliarlo.
