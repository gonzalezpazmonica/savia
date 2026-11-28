---
version_bump: patch
section: Fixed
---

### Fixed

- El gate de soberanía de datos deja de dar por buena una respuesta rota del clasificador: si el clasificador o el decisor devuelven algo vacío, que no es JSON o sin una acción reconocible, la escritura se bloquea (antes contaba como «permitido»). Lo mismo en el plugin de OpenCode, donde además el clasificador no recibía el texto y nunca llegaba a decidir.
- El gate revisa el texto entero: un secreto escrito después de los primeros 20 000 caracteres, en el cuarto bloque base64 o en la mitad de un fichero existente más allá de los 10 000 primeros ya no pasa. El clasificador sigue leyendo solo el principio; las comprobaciones de secretos, todo.
- La carpeta `projects/` ya no se salta entera: solo queda exento lo que git ignora. Los ficheros públicos de los proyectos de producto se revisan en el gate (Claude Code y OpenCode) y en el pre-commit; en ellos una IP de red local avisa en vez de bloquear, porque sus tests y docs las usan como ejemplo.
- El revisor de acciones bloquea en tier 3/4 si falta `scripts/action-review.py`, igual que si falta python3.
- `block-force-push`, el gate de soberanía y el revisor de acciones usan `jq`, `git` y `python3` solo de directorios del sistema que el agente no puede escribir: un `jq` falso en `~/.local/bin` ya no los desactiva. En macOS con Homebrew, la operadora puede fijar `SAVIA_TRUSTED_BIN_DIRS=/usr/bin:/bin:/opt/homebrew/bin`.
