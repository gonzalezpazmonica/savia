---
version_bump: patch
section: Fixed
---

### Fixed

- `render_unit` sustituye con awk (sin programa interpolado), escapa los valores según el campo de systemd (Exec*, Environment=, *Paths=, Documentation=) y exige que la unidad tenga marcadores; `placeholder_subst` admite `required` y el sintetizador de voz lo usa para `{out}`. El orquestador de specs en paralelo mantiene `{worktree}` opcional (el worker recibe `SPEC_WORKER_WORKTREE` por entorno).
