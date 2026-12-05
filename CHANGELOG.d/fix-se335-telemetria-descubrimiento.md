---
version_bump: patch
section: Fixed
---

### Fixed

- Telemetría de «cúpulas primero» (SE-335/SE-336): el hook que mide el orden de descubrimiento reconoce los nombres reales de Claude Code (Grep, Glob y Read con mayúscula) y el grep lanzado por Bash, que registra aparte como `Bash:grep`, `Bash:rg`, `Bash:find` o `Bash:git-grep` aunque vaya tras `sudo`, `time`, `env`, una asignación de variable, `bash -c` o `xargs` con opciones. `vault_rag` y el resto de consultas a cúpulas cierran el turno; `vault_write`, `vault_rag_sync` y `vault_index` no, porque escriben o reindexan. El informe de turnos deja fuera las filas que no escribió el hook (restos de tests con fecha no válida) y dice cuántas ha descartado.
