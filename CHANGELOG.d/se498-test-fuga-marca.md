---
version_bump: patch
section: Fixed
---

### Fixed

- Los tests del plano de control (SE-498) ya no pueden escribir la marca de instalación del repo que los ejecuta. El banco común deja a cada test en su propio `git init` dentro de su directorio temporal; antes heredaba el cwd de bats, y la causa más probable (mecanismo reproducido; no hay log de esa ejecución) es una prueba de mutación del 16 de noviembre lanzada desde un worktree, que dejó la marca del repo real apuntando a un temporal de bats y acabó parando el plano en LOST_STATE el 1 de diciembre.
- `scripts/savia-control.py` rechaza (exit 2, `CONTROL_DIR_TEMPORARY`) crear la marca con un directorio de control bajo un temporal (`TMPDIR`, `/tmp`, `/var/tmp`, `BATS_*`) cuando el repo no está también bajo un temporal. El repo se decide por el directorio que contiene la marca (git-common-dir), no por el toplevel del worktree: un worktree bajo un temporal de un repo real también se rechaza. Un repo de test en `/tmp` con su directorio en `/tmp` sigue funcionando.
- Test guardián nuevo: las suites del plano dejan intacto el hash de la marca del repo que las ejecuta, y el mutante «marca desde cwd» lanzado desde un worktree ya no crea la marca común.
