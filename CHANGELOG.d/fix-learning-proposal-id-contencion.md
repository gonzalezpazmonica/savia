---
version_bump: patch
section: Fixed
---

### Fixed

- learning-proposal.sh valida `--id` con lista blanca (`[A-Za-z0-9._-]`, sin `..`, sin punto inicial) y comprueba que la ruta resuelta queda dentro del directorio de salida y no es un enlace simbólico: `--id ../../.claude/profiles/x` ya no escribe fuera de `docs/learning-proposals/`. Reutiliza `scripts/lib/path-contain.sh`; `--id` sin valor termina con rc=2 (antes de este arreglo abortaba por `set -u`; un primer arreglo lo dejó en bucle infinito).
