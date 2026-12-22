---
version_bump: patch
section: Fixed
---

### Fixed

- Guard de commit: un alias de shell de git (`alias.x=!git -C <otro repo> commit`) ya no se atribuye al repo invocador; su destino es desconocido y el guard falla cerrado (auditoría aud13, `scripts/lib/git_op_targets.py`). La cadena de alias se resuelve hasta 5 niveles, una consulta por nivel: un alias que acaba en uno de shell, un ciclo o una cadena demasiado profunda también dan destino desconocido.
