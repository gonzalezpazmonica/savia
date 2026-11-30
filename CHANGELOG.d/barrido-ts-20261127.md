---
version_bump: patch
section: Fixed
---

### Fixed

- Barrido de seguridad TS/JS: `savia-vaults backup create|restore` ya no ejecuta órdenes con un nombre de carpeta `$(…)` (tar y curl sin shell; la credencial de Nextcloud deja de ir en argv); el guard `block-proposal-as-source` llama a git sin shell y vuelve a detectar ficheros que solo existen en ramas `agent/*`; `tdd-gate` deja de lanzar con rutas que tienen metacaracteres de regex. Informe en `docs/evidence/barridos/20261127-barrido-ts.md`
