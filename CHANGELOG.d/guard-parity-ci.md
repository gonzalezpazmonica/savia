---
version_bump: patch
section: Security
spec: SE-510
---

### Security

- La CI comprueba que los guards de Claude Code (bash) y los de OpenCode (TS) dan el mismo veredicto ante las mismas órdenes, incluidas las evasiones reales que se colaron antes (sudo dentro de un sandbox, prefijos como LANG=C, subshell, git -C, órdenes encadenadas). Si uno bloquea y el otro no, la CI falla. Sin el entorno de OpenCode instalado, el gate falla en vez de saltarse.
- Queda una diferencia conocida y anotada: si un `echo` menciona `git push --force`, OpenCode lo bloquea y Claude Code no. OpenCode es así de estricto a propósito (revisión de seguridad #1348). El gate solo admite diferencias anotadas en las que OpenCode bloquea más, nunca menos, y falla si una anotada deja de darse.
