---
version_bump: patch
section: Fixed
---

### Fixed

- Seguridad (L7): el check `confid` del Standards Compliance Gate juzga la confidencialidad con el escáner de la base (`--base` o, sin él, la base de merge con origin/main), extraído con `git show` a un temporal propio, como el job «Confidentiality scan (PR)». Una PR que rebaja su escáner ya no pone el gate en verde. Si la base no tiene escáner, no tiene el modo `--pr-base` o no se resuelve, falla cerrado; fuera de un repo git usa el escáner del árbol de trabajo y lo dice.
