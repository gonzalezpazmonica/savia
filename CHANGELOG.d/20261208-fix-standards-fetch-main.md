---
version_bump: patch
section: Fixed
---

El Standards Compliance Gate fallaba en el check de confidencialidad sin que hubiera ningún dato sensible: el job traía main con `--depth=1` y, si main había avanzado desde la base de la PR, `git merge-base origin/main HEAD` no encontraba el punto de bifurcación y el gate fallaba cerrado. El job trae ahora main completo (sin tocar el escáner ni sus excepciones).
