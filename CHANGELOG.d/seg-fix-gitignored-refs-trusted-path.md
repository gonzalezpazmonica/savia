---
version_bump: patch
section: Fixed
---

### Fixed

- En el plugin de OpenCode, el guard que impide citar rutas internas en ficheros públicos ya no se salta la carpeta `projects/` entera ni cualquier ruta que contenga `projects/` (por ejemplo `docs/projects/`): solo queda exento lo que git ignora o lo que está fuera de todo repo, igual que en el gate de soberanía.
- En el plugin de OpenCode, el gate de soberanía y el de rutas internas preguntan a git si un destino está ignorado usando solo un `git` de directorios del sistema. Antes, un `git` falso delante en el PATH, o cualquier error real de git dentro del repo, se leía como «fuera de todo repo» y el destino quedaba exento; ahora solo «not a git repository» conserva la exención y cualquier otro error hace que se escanee.
- En el plugin de OpenCode, para decidir si un destino está ignorado solo cuenta lo que ignora el propio repo. Antes, un `*` en la lista global de ignorados del usuario (`~/.gitconfig` o `~/.config/git/ignore`), o variables de entorno de git heredadas, hacían «ignorado» cualquier destino y lo dejaban sin escanear.
