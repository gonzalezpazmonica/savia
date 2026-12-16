---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lib/ado-confirm.sh`: la verificación de la firma de aprobación de Azure DevOps ya no confía en el entorno del agente. Usa `python3` y `openssl` por ruta absoluta (`/usr/bin`, `/bin`) y, en el proceso hijo, quita `LD_*`, `PYTHON*` y el `PATH`. Antes, un `openssl` o `python3` falso en el `PATH`, o un `LD_PRELOAD`, podía dar por buena una firma inventada y autorizar una escritura sin la passphrase de la persona. Los tests cubren los tres vectores. La cabecera del fichero dice ahora qué garantiza y qué no.
