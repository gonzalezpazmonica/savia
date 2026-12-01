---
version_bump: patch
section: Fixed
---

### Fixed

- SE-511 medición por frontends: Claude Code cuenta ahora `.claude/rules/**/*.md` (los que declaran `paths:` se omiten y se declaran) y `CLAUDE.local.md`, que carga en cada turno sin `@import`. La línea base versionada de Claude Code sube de 6.064 a 7.104 (cal); `--versioned` y el trinquete no cambian. La evidencia declara que la banda del proxy es de ajuste y no de validación, y que el commit medido es la base de la rama.
