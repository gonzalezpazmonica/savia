---
version_bump: patch
section: Fixed
---

### Fixed

- Guard de commit: un alias de shell de git (`alias.x=!git -C <otro repo> commit`) ya no se atribuye al repo invocador; su destino es desconocido y el guard falla cerrado (auditoría aud13, `scripts/lib/git_op_targets.py`).
