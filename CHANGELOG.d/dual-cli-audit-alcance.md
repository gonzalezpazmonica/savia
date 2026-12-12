---
version_bump: patch
section: Fixed
---

### Fixed

- dual-cli: la política de autonomía ya no acepta rutas con `..`, absolutas o con NUL (`src/../../secrets/x` se colaba como dentro de `src/*`); se normaliza `./` y todo lo demás pide a la persona.
- dual-cli: el lanzador de Codex bloquea cualquier `--add-dir` que no sea el worktree, el directorio de ejecución o el git-common-dir del worktree (antes aceptaba p. ej. `~/.ssh` con escritura).
