---
version_bump: patch
section: Fixed
---

### Fixed

- La puerta de escritura por shell trata igual en Python y en OpenCode una letra no ASCII dentro del grupo de opciones de un intérprete (`perl -pé'…'`): no es una opción válida, así que ya no se confunde con código en línea en un lado y se deja pasar en el otro.
