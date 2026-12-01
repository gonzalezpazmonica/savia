---
version_bump: patch
section: Fixed
---

### Fixed

- El gate de soberanía de datos deja de dar por buena una respuesta rota del clasificador: si el clasificador o el decisor devuelven algo vacío, que no es JSON o sin una acción reconocible, la escritura se bloquea (antes contaba como «permitido»). Lo mismo en el plugin de OpenCode, donde además el clasificador no recibía el texto y nunca llegaba a decidir.
- El gate revisa el texto entero: un secreto escrito después de los primeros 20 000 caracteres, en el cuarto bloque base64 o en la mitad de un fichero existente más allá de los 10 000 primeros ya no pasa. El clasificador sigue leyendo solo el principio; las comprobaciones de secretos, todo.
- La carpeta `projects/` ya no se salta entera: solo queda exento lo que git ignora. Los ficheros públicos de los proyectos de producto se revisan en el gate (Claude Code y OpenCode) y en el pre-commit; en ellos una IP de red local avisa en vez de bloquear, porque sus tests y docs las usan como ejemplo.
- La rebaja de «IP de red local avisa» se limita a la carpeta `projects/` del propio workspace: un `docs/projects/` o el `projects/` de otro repositorio ya no la aprovechan y una IP interna ahí bloquea.
- En el plugin de OpenCode, los scripts del clasificador (y el `jq`, `python3` y `curl` que usan) corren con el PATH de directorios del sistema y sin `BASH_ENV` ni variables `PYTHON*` heredadas: un `jq` falso en `~/.local/bin` ya no se inventa el permiso del decisor. Es lo que ya hacía el gate de Claude Code.
- El revisor de acciones bloquea en tier 3/4 si falta `scripts/action-review.py`, igual que si falta python3.
- `block-force-push`, el gate de soberanía y el revisor de acciones usan `jq`, `git` y `python3` solo de directorios del sistema que el agente no puede escribir: un `jq` falso en `~/.local/bin` ya no los desactiva. El plugin de OpenCode hace lo mismo con `git` y con el `bash` que ejecuta el clasificador. En macOS con Homebrew, la operadora puede fijar `SAVIA_TRUSTED_BIN_DIRS=/usr/bin:/bin:/opt/homebrew/bin`.
- Con el servicio de Shield encendido, su permiso ya no se salta las comprobaciones de secretos: el servicio no comprueba quién responde en su puerto, recorta el texto y exime `projects/` por nombre, así que el gate pasa siempre sus propias comprobaciones de claves, tokens y cadenas de conexión. Si el servicio bloquea, se bloquea.
- Un fichero con miles de bloques base64 (un lockfile grande, o relleno a propósito) ya no acerca el gate al límite de tiempo del hook: todos los bloques se revisan en un único proceso. Sin python3, se revisan uno a uno hasta 1000 y, por encima, se bloquea.
- Un `~/.gitconfig` roto o con una lista de exclusiones que lo ignora todo ya no deja exento un fichero público de `projects/`: la comprobación de git no lee la configuración global y solo «no es un repositorio git» cuenta como fuera de repo; cualquier otro error revisa el fichero.
- El clasificador se ejecuta con el mismo bash que el gate (en macOS el del sistema es demasiado viejo y dejaba al clasificador sin respuesta).
- El aviso del pre-commit ya no recomienda mover datos sensibles a `projects/`, que ahora también se revisa.
- Los tests negativos de guardas (`scripts/guardrail-negative-tests.sh`) se paran si no pueden crear su carpeta temporal. Antes seguían sin ella y hacían un commit vacío «init» en el repo desde el que se lanzaban, por ejemplo al correr la validación local con `/tmp` lleno.
- El test de contrato «sin jq» de SE-453 vuelve a probar de verdad la rama sin jq de `block-force-push`: como el guard ahora rehace su PATH desde los directorios del sistema, quitar `jq` del PATH ya no bastaba y el test volvía a encontrar el `jq` real; ahora también fija la lista de directorios de confianza.
