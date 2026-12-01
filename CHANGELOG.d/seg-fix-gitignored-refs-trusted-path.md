---
version_bump: patch
section: Fixed
---

### Fixed

- El guard que impide citar rutas internas en ficheros públicos ya no se salta la carpeta `projects/` entera ni cualquier ruta que contenga `projects/` (por ejemplo `docs/projects/`): solo queda exento lo que git ignora o lo que está fuera de todo repo, igual que en el gate de soberanía. Vale para Claude Code y para el plugin de OpenCode. Si falta un `jq` de confianza o la entrada llega rota, bloquea en vez de dejar pasar.
- Ocho guards más de seguridad, fusión, credenciales y memoria (fugas de credenciales, infraestructura destructiva, ficheros de PAT, disciplina git de agentes, validación global de Bash, memoria verificada, commit en main y cambio de rama con cambios sin guardar) usan `jq` y `python3` solo de directorios del sistema que el agente no puede escribir: un `jq` o un `python3` falso puesto delante en el PATH ya no los apaga.
- En el plugin de OpenCode, el gate de soberanía y el de rutas internas preguntan a git si un destino está ignorado usando solo un `git` de directorios del sistema. Antes, un `git` falso delante en el PATH, o cualquier error real de git dentro del repo, se leía como «fuera de todo repo» y el destino quedaba exento; ahora solo «not a git repository» conserva la exención y cualquier otro error hace que se escanee.
- En el plugin de OpenCode, para decidir si un destino está ignorado solo cuenta lo que ignora el propio repo. Antes, un `*` en la lista global de ignorados del usuario (`~/.gitconfig` o `~/.config/git/ignore`), o variables de entorno de git heredadas, hacían «ignorado» cualquier destino y lo dejaban sin escanear.
