---
version_bump: minor
section: Changed
---

### Changed

- SE-508 S1: la lista de webs que Savia abre sin preguntar suma GitHub (github.com, raw.githubusercontent.com), claude.com y la documentación vista en la medida (platform.claude.com, www.first.org, www.cisa.gov), como eligió la operadora. Cada instalación puede tener su propia lista en ~/.savia/webfetch-allow-hosts; solo puede quitar webs de la del repositorio, nunca añadirlas, y si está vacía o mal escrita no pasa ninguna
- SE-508 S1: la pregunta por una web fuera de la lista es la de la escena confirmada («Savia quiere abrir una web que no está en tu lista. Sitio: X. ¿La abro?»). Sin nadie delante, la web se rechaza sin pregunta y el registro de decisiones guarda «se bloqueó una web fuera de tu lista: X»; si no se puede guardar, el rechazo lo dice. Igual en Claude Code y en OpenCode. Llevar esa línea al aviso de la mañana (pulse inbox) queda pendiente: hoy nadie lee el registro
- SE-508 S1: las pruebas de S1 corren en la CI de cada PR, en el mismo paso que las de paridad del guard (con TypeScript obligatorio), y un test comprueba que siguen ahí sin fallos ocultos
