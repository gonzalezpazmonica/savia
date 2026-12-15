---
version_bump: patch
section: Fixed
---

### Fixed

- dual-cli: la política de autonomía ya no acepta rutas con `..`, absolutas o con NUL (`src/../../secrets/x` se colaba como dentro de `src/*`); se normaliza `./` y todo lo demás pide a la persona.
- dual-cli: la política de autonomía rechaza también cualquier ruta con `\` o unidad `X:` (`src\a.py` casaba con `src/*` tras normalizar, pero en POSIX es otro fichero).
- dual-cli: `--add-dir` que no se puede resolver (bucle de enlaces, error de E/S) se bloquea en vez de permitirse.
- dual-cli: riesgo aceptado, no resuelto: el git-common-dir permitido en `--add-dir` da a Codex escritura sobre `.git/hooks` y `config` del repo principal; el commit lo hace la orquestadora y queda para decisión de la operadora retirarlo.
- dual-cli: el lanzador de Codex bloquea cualquier `--add-dir` que no sea el worktree, el directorio de ejecución o el git-common-dir del worktree (antes aceptaba p. ej. `~/.ssh` con escritura).
