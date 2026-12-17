### Fixed
- `savia-orchestrator-helper.sh`: ROOT por defecto = repo del script (no el cwd); `inline-prompt` rechaza nombres con `/` o `..` y symlinks; `wrap` rechaza un fichero de estado symlink. Tests independientes de Codex en `tests/codex/test-orquestador-helper-codex.bats`.
