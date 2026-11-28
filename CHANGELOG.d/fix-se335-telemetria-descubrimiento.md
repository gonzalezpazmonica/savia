---
version_bump: patch
section: Fixed
---

### Fixed

- Telemetría de «cúpulas primero» (SE-335/SE-336): el informe de turnos deja fuera las filas que no escribió el hook (restos de tests con fecha no válida) y dice cuántas ha descartado. El arreglo del hook, que pasa a reconocer Grep, Glob y Read de Claude Code, el grep lanzado por Bash y vault_rag con el resto de consultas a cúpulas, va en un parche aparte para `.claude/hooks/`.
