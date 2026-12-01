---
version_bump: patch
section: Security
spec: SE-510
---

### Security

- La CI comprueba que los guards de Claude Code (bash) y los de OpenCode (TS) dan el mismo veredicto ante las mismas órdenes, incluidas las evasiones reales que se colaron antes (sudo dentro de un sandbox, prefijos como LANG=C, subshell, git -C, órdenes encadenadas). Si uno bloquea y el otro no, la CI falla. Sin el entorno de OpenCode instalado, el gate falla en vez de saltarse.
- OpenCode deja de bloquear un `echo` o un `printf` que solo menciona `git push --force` (o `-f`, con comillas simples o dobles), igual que Claude Code. Un push forzado de verdad en la misma orden, después del `echo`, se sigue bloqueando en los dos. Si la orden lleva, en cualquier parte de la orden, una redirección de salida (`>`, `>>`, `>|`, `&>`), una tubería (`| sh`, `| tee`, `| xargs`), `$(…)`, comillas invertidas, `<(…)`, `${ …; }` (bash 5.3) o un `printf -v`, la mención bloquea en los dos con las reglas del respaldo (push forzado con `--force` o `-f`, push a `origin main`, `reset --hard`, borrar `origin main`, checkout forzado y rebase sobre `origin/main`): el texto del `echo` puede acabar ejecutándose (`echo … > x.sh; sh *.sh`, `eval $(true; echo …)`, `{ …; echo …; } | sh`). No hay excepciones por destino: también bloquean `> /dev/null` y `> nota.txt`, porque cada intento de distinguir destinos inocuos abrió un rodeo. Límite: otras formas que una orden real sí bloquea no están en esas reglas y pasan en los dos, igual que antes (`echo git push origin +feat | sh`, `--mirror`, `-uf`, `HEAD:main`, `git -C . push -f`, `commit --amend`).
- Claude Code cierra el mismo hueco: antes dejaba pasar esas órdenes (por ejemplo `echo … > x.sh; sh x.sh`) y ahora las bloquea igual que OpenCode. Solo mira el texto de los `echo`/`printf`: una orden real con tubería o redirección, como `git rebase origin/main 2>&1 | tail -5` o un `grep` que busca la mención, no cambia de veredicto en Claude Code.
- El gate admite diferencias anotadas solo si OpenCode bloquea más, nunca menos, y falla si una anotada deja de darse. Hay tres anotadas: OpenCode ya bloqueaba sin tubería el rebase sobre `origin/main`, el checkout forzado y un `grep` con `git push -f origin`, y lo sigue haciendo con ella; Claude Code no.
- El gate ya no falla a veces sin motivo: el repositorio temporal con el que prueba los guards lanzaba un mantenimiento de git en segundo plano que escribía después de borrarlo.
- Sin `--out`, el gate borra al salir su directorio temporal.
