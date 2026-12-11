---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/merge-sprint.sh`: la validación de grant y TTL (`live_gate`) se repite inmediatamente antes de reservar en F5, después de todas las lecturas de red de la PR (estado, metadatos, borrador y, en modo cola, método e id). Entre esa revalidación y `gh pr merge` quedan la reserva y su sello; en una reanudación con reserva previa, `f5 reserve` consulta además el estado de la PR por red, y en modo cola media `queue_set`. Por eso, tras reservar y sellar (`mark_submitted`) se vuelve a validar grant y TTL justo antes de la orden de fusión o de la mutación de cola: si el grant caduca o se revoca en esa ventana no se emite la orden, se libera la reserva y la PR vuelve a Draft (ledger `PARK revalidacion_final`). Antes, un grant revocado o caducado durante la lectura de borrador o la comprobación de metadatos no se veía y la fusión seguía adelante.
- Pieza 2 de 3 del endurecimiento. Tests en `tests/test-merge-sprint-final-gate.bats`: grant caducado o revocado entre las dos validaciones (sin fusión, sin reserva, PR a Draft), ausencia de lecturas entre la revalidación y la fusión, y cabeza movida tras validar (rechazada por `--match-head-commit`).
