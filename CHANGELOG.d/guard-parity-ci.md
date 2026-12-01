---
version_bump: patch
section: Security
spec: SE-510
---

### Security

- La CI comprueba que los guards de Claude Code (bash) y los de OpenCode (TS) dan el mismo veredicto ante las mismas órdenes, incluidas las evasiones reales que se colaron antes (sudo dentro de un sandbox, prefijos como LANG=C, subshell, git -C, órdenes encadenadas). Si uno bloquea y el otro no, la CI falla. Sin el entorno de OpenCode instalado, el gate falla en vez de saltarse.
- OpenCode deja de bloquear un `echo` o un `printf` que solo menciona `git push --force` (o `-f`, con comillas simples o dobles), igual que Claude Code. Un push forzado de verdad en la misma orden, después del `echo`, se sigue bloqueando en los dos. Lo que el texto del `echo` llega a ejecutar (si se pasa a `sh`, o lleva `$(…)` dentro) también se sigue bloqueando.
- El gate admite diferencias anotadas solo si OpenCode bloquea más, nunca menos, y falla si una anotada deja de darse. Hoy no hay ninguna anotada.
- Sin `--out`, el gate borra al salir su directorio temporal.
