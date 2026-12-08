---
version_bump: patch
section: Fixed
---

### Fixed

- PR 1771, revisión r1: el candado de la lista base de `path-contain` (`scripts/path-contain-lint.sh --base-ref`) no lo invocaba ningún check, así que una PR podía añadir un `rm -rf "$x"` y su línea en la lista y pasar. Ahora lo ejecuta la comprobación obligatoria `validate-ci-local.sh --fresh-only` contra `origin/main`. Si `origin/main` es válida pero aún no tiene lista base (esta primera PR), se acepta con un aviso; una referencia ilegible sigue fallando cerrado.
- Tests más estrictos: el de mutantes exige que el fallo venga de la guarda (`ABORTA`) y el de referencia ilegible exige rc 1 y el motivo, no solo «distinto de 0».
