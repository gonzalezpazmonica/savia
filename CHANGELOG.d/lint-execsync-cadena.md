---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-execsync-cadena.sh` (lección L3, parte TS/JS): lista cada `execSync(`/`exec(`/`execAsync(` y cada `spawn(`/`spawnSync(` con `shell: true` cuyo primer argumento es una plantilla con `${`, una concatenación con partes no literales o una variable, en `.opencode/`, `scripts/opencode-plugin/` y `projects/*/src`. La forma correcta es `execFileSync(bin, [args])` o `spawn(bin, [args])` sin shell. Lista base de main en `tests/baselines/lint-execsync-cadena.tsv` (0 casos); el código anterior a #1683 da 5 hallazgos. Test en `tests/test-lint-execsync-cadena.bats`
