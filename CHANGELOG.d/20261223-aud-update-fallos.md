### Fixed

- El pre-commit que instala `scripts/install-git-hooks.sh` respeta los fallos y bloqueos de sus revisiones. Hay que volver a ejecutar el instalador para actualizar hooks ya instalados.
- `scripts/opencode-install.sh` conserva la configuración local de `opencode.json`: fusiona su entrada y escribe de forma atómica.
- `scripts/savia-install.sh` informa de los pasos fallidos en vez de decir que ha completado, y termina con código 1: `install.sh` muestra entonces un aviso en lugar de dar la consolidación por buena.
