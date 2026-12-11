---
version_bump: patch
section: Fixed
---

### Fixed

- `digest-extract.sh`: la contención en el workspace compara directorios sobre rutas canónicas (antes por prefijo de texto, y `<root>-escape/x` pasaba) y escribe en la ruta canónica validada. `meetings_auto_digest.py` termina con código 1 si algún transcript falla. Si `realpath` no está o falla, `digest-extract.sh` rechaza la extracción con rc=1 en vez de usar la ruta sin resolver; lo mismo vale para `--output` y para la raíz del workspace al escribir la salida.
