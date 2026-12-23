---
version_bump: patch
section: Fixed
---

- `learning-rollback.sh` codifica el registro como JSON válido sea cual sea el motivo y sale con 6 si no puede escribirlo, en vez de informar éxito
- `loop-budget-check.sh` bloquea cada skill mientras lee y escribe su presupuesto (sumas concurrentes ya no se pierden) y rechaza rutas de estado que sean enlaces simbólicos
- `loop-verify.sh` escapa la ruta del worktree dentro de la orden `cd` del prompt
