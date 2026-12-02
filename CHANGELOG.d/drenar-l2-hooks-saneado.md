---
version_bump: patch
section: Fixed
---

### Fixed

- Los hooks de saneado `context-sanitize-input.sh` y `memory-write-sanitize.sh` ya no meten datos en el texto de su programa Python (clase L2): la telemetría la escribe un programa constante que recibe los valores por argv, la lectura de respaldo sin jq toma el JSON por stdin y el texto analizado va al normalizador como `--text=VALOR`, de modo que un contenido que empiece por guion ya no lo tumba y deja pasar caracteres bidi en modo block. Antes, un `SAVIA_REDTEAM_MODE` con comillas ejecutaba código o falseaba `decision`. Test nuevo `tests/test-hooks-saneado-argv.bats`.
