---
version_bump: patch
section: Security
spec: SE-510
---

### Security

- La CI comprueba que los guards de Claude Code (bash) y los de OpenCode (TS) dan el mismo veredicto ante las mismas órdenes, incluidas las evasiones reales que se colaron antes (sudo dentro de un sandbox, prefijos como LANG=C, subshell, git -C, órdenes encadenadas). Si uno bloquea y el otro no, la CI falla. Sin el entorno de OpenCode instalado, el gate falla en vez de saltarse.
- OpenCode deja de bloquear un `echo` o un `printf` que solo menciona `git push --force` (o `-f`, con comillas simples o dobles), igual que Claude Code. Un push forzado de verdad en la misma orden, después del `echo`, se sigue bloqueando en los dos. Si la orden lleva `$(…)`, comillas invertidas, `<(…)`, `${ …; }` (bash 5.3) o una tubería en cualquier parte de la orden, OpenCode no deja pasar la mención: el texto del `echo` puede acabar ejecutándose (`eval $(true; echo …)`, `eval ${ true; echo …; }`, `sh <<< $(…)`, `{ …; echo …; } | sh`). Tampoco la deja pasar si el `echo`/`printf` lleva redirección de salida a algo que puede ejecutarlo (`echo … > x.sh; sh x.sh`, `>> ~/.bashrc`, `.git/hooks/…`, la entrada de un `coproc`) o es un `printf -v`, que guarda el texto en una variable. Redirigir a `/dev/null` o a un fichero de notas (`> nota.txt`) sigue pasando.
- El gate admite diferencias anotadas solo si OpenCode bloquea más, nunca menos, y falla si una anotada deja de darse. Hay nueve anotadas: las órdenes de arriba que ejecutan el texto del `echo`, que OpenCode bloquea y Claude Code todavía no.
- Sin `--out`, el gate borra al salir su directorio temporal.
