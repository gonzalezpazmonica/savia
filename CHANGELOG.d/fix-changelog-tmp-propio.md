---
version_bump: patch
section: Security
---

### Security

- **`scripts/pr-plan-gates.sh` (G4) y `scripts/resolve-pr-conflicts.sh`**: al resolver un conflicto de `CHANGELOG.md` ya no usan ficheros con nombre fijo en `/tmp`, sino un directorio propio por ejecución que se borra al terminar. Antes, dos trabajadores en paralelo podían colarse la entrada del otro en su CHANGELOG o dejar marcas de conflicto (36 y 26 contaminaciones en 30 ejecuciones simultáneas). Si no se puede crear el directorio, G4 aborta el merge en vez de seguir.
