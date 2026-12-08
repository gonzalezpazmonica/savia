---
version_bump: patch
section: Security
---

### Security

- Los cuatro `rm -rf` de temporales que llegaron a main después de congelar la lista base de contención (`gates-basura-sweep.sh`, `pr-plan-gates.sh`, `resolve-pr-conflicts.sh`, `standards-compliance-gate.sh`) comprueban ahora con `require_contained` que el temporal está dentro de su directorio raíz; si no, fallan sin borrar nada. La lista base no crece.
- `resolve-pr-conflicts.sh` sigue funcionando desde la copia de tres ficheros que hace el auto-rebase: sin `lib/` aplica la misma comprobación.
- `standards-compliance-gate.sh` y `gates-basura-sweep.sh` cargan `lib/path-contain.sh` antes de crear su temporal: si falta la librería, fallan sin dejar un directorio huérfano.
- `path-contain-lint.sh` compara en orden de bytes: con locale es_ES o en_US, `sort` y `comm` ordenaban distinto y la diferencia podía salir mal.
