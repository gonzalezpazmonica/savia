---
version_bump: patch
section: Fixed
---

### Fixed

- En el plugin de OpenCode, el guard que impide citar rutas internas en ficheros públicos ya no se salta la carpeta `projects/` entera ni cualquier ruta que contenga `projects/` (por ejemplo `docs/projects/`): solo queda exento lo que git ignora o lo que está fuera de todo repo, igual que en el gate de soberanía.
- En el plugin de OpenCode, el gate de soberanía y el de rutas internas preguntan a git si un destino está ignorado usando solo un `git` de directorios del sistema. Antes, un `git` falso delante en el PATH, o cualquier error real de git dentro del repo, se leía como «fuera de todo repo» y el destino quedaba exento; ahora solo «not a git repository» conserva la exención y cualquier otro error hace que se escanee.
- En el plugin de OpenCode, para decidir si un destino está ignorado solo cuenta lo que ignora el propio repo. Antes, un `*` en la lista global de ignorados del usuario (`~/.gitconfig` o `~/.config/git/ignore`), o variables de entorno de git heredadas, hacían «ignorado» cualquier destino y lo dejaban sin escanear.
- En Claude Code, el guard que impide citar rutas internas en ficheros públicos ya no se salta la carpeta `projects/` entera ni cualquier ruta que contenga `projects/`: solo queda exento lo que git ignora o lo que está fuera de todo repo. Si falta un `jq` de confianza o la entrada llega rota, bloquea en vez de dejar pasar.
- Ocho guards más de seguridad, fusión, credenciales y memoria (fugas de credenciales, infraestructura destructiva, ficheros de PAT, disciplina git de agentes, validación global de Bash, memoria verificada, commit en main y cambio de rama con cambios sin guardar) usan `jq` y `python3` solo de directorios del sistema que el agente no puede escribir: un `jq` o un `python3` falso puesto delante en el PATH ya no los apaga.
- En Claude Code, el gate de soberanía y el de rutas internas deciden si un destino está ignorado igual que el plugin: solo cuenta lo que ignora el propio repo (ni la lista global de ignorados ni variables de git heredadas) y solo «not a git repository» conserva la exención de fuera de repo; cualquier otro error de git hace que se escanee.
- En Claude Code, el guard de memoria verificada bloquea una escritura hacia la memoria automática cuya entrada llega rota (JSON truncado o mal formado). Antes la dejaba pasar sin comprobar si citaba su fuente.
- En Claude Code, el guard de memoria verificada exige cita a la memoria automática de cualquier proyecto. Antes solo miraba la carpeta de una instalación concreta y la memoria de los demás proyectos quedaba sin comprobar. Aviso para operadores: desde ahora se comprueba también tu memoria automática; una memoria con frontmatter cuyo `type:` sea reference, feedback, user o project cuenta como citada, tanto en la primera columna como anidado bajo `metadata:` (el formato actual de Claude Code).
- En Claude Code, el guard de rutas internas bloquea cuando el contenido que se escribe no es texto y no puede leerlo. Antes lo dejaba pasar sin escanear.
- En Claude Code, el guard de ficheros de PAT sin un `jq` de confianza ya no bloquea todas las escrituras porque «pat» aparecía dentro de la palabra «path»: solo bloquea si la entrada nombra un PAT, un token o un secreto.
