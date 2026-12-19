---
version_bump: patch
section: Fixed
---

### Fixed

- El chequeo de workflows (`workflow-hmac-check.py`) ya reconoce la cabeza de la PR escrita con índices, comillas simples o dobles, espacios y mayúsculas (`github['event']['pull_request']['head']['sha']`): antes solo veía la forma con puntos y esa evasión llegaba a `with.ref` bajo `pull_request_target`. La expresión se normaliza a una forma canónica; un índice calculado o un acceso que no se puede normalizar cuenta como cabeza de la PR (falla cerrado).
