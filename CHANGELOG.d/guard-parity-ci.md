---
version_bump: patch
section: Security
spec: SE-510
---

### Security

- La CI comprueba que los guards de Claude Code (bash) y los de OpenCode (TS) dan el mismo veredicto ante las mismas órdenes, incluidas las evasiones reales que se colaron antes (sudo dentro de un sandbox, prefijos como LANG=C, subshell, git -C, órdenes encadenadas). Si uno bloquea y el otro no, la CI falla. Sin el entorno de OpenCode instalado, el gate falla en vez de saltarse.
- OpenCode deja de bloquear un `echo` o un `printf` que solo menciona `git push --force` (o `-f`, con comillas simples o dobles), igual que Claude Code. Un push forzado de verdad en la misma orden, después del `echo`, se sigue bloqueando en los dos. Si la orden lleva, en cualquier parte de la orden, una redirección de salida (`>`, `>>`, `>|`, `&>`), una tubería (`| sh`, `| tee`, `| xargs`), `$(…)`, comillas invertidas, `<(…)`, `${ …; }` (bash 5.3) o un `printf -v`, la mención bloquea en los dos, como una orden real: el texto del `echo` puede acabar ejecutándose (`echo … > x.sh; sh *.sh`, `eval $(true; echo …)`, `{ …; echo …; } | sh`). No hay excepciones por destino: también bloquean `> /dev/null` y `> nota.txt`, porque cada intento de distinguir destinos inocuos abrió un rodeo.
- Claude Code cierra el mismo hueco: antes dejaba pasar esas órdenes (por ejemplo `echo … > x.sh; sh x.sh`) y ahora las bloquea igual que OpenCode.
- El gate admite diferencias anotadas solo si OpenCode bloquea más, nunca menos, y falla si una anotada deja de darse. Hoy no hay ninguna anotada.
- El gate ya no falla a veces sin motivo: el repositorio temporal con el que prueba los guards lanzaba un mantenimiento de git en segundo plano que escribía después de borrarlo.
- Sin `--out`, el gate borra al salir su directorio temporal.
