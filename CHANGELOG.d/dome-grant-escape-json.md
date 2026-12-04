---
version_bump: patch
section: Fixed
---

### Fixed

- Guard de cúpulas (Claude Code): sin registro, el atajo del hook ya no se deja engañar por un escape JSON en la llamada (por ejemplo, el escape de «-» dentro de `dome-grant.sh`): la llamada que lleva cualquier escape `\u` o `\/` pasa al núcleo, que decodifica y pregunta. Antes el atajo buscaba el texto sin decodificar y dejaba pasar una orden que el núcleo sí habría preguntado (Codex r3i en #1784). El cambio del hook va como parche porque los trabajadores no editan `.claude/hooks`; el test r3i está en rojo hasta que se aplique.
