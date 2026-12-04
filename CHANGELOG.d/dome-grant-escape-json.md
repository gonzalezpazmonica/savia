---
version_bump: patch
section: Fixed
---

### Fixed

- Guard de cúpulas (Claude Code): sin registro, el atajo del hook ya no se deja engañar por un escape JSON ni por comillas en la llamada. Cualquier barra invertida (`\u`, `\/`, `\"`, `\\`) o cualquier mención de «dome» o «grant», aunque esté partida con comillas (`dome""-grant`, `dome-gr''ant`), pasa al núcleo, que decodifica, deshace las comillas y pregunta. Antes el atajo buscaba el texto sin decodificar y dejaba pasar órdenes que el núcleo sí habría preguntado (Codex r3i y revisión r1 de la 3.ª pasada en #1784). Siguen sin cubrirse, por declarado, los comodines, las variables (`$x`) y los intérpretes. El cambio del hook va como parche porque los trabajadores no editan `.claude/hooks`; los tests r3i y de comillas están en rojo hasta que se aplique.
