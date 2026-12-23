---
version_bump: patch
section: Fixed
---

### Fixed

- Un fallo de git ya no se toma por «no hay trabajo pendiente». `nidos remove`
  sin `--force` y la limpieza de worktrees viejos no borran nada si git no
  responde, y dicen qué consulta falló. `nidos remove` sin `--force` tampoco
  borra el árbol a la fuerza cuando git rechaza retirarlo.
- Dos ejecuciones paralelas de specs ya no pueden compartir worktree: cada
  nombre se reserva antes de lanzar y la segunda se para con un aviso. Si una
  ejecución muere a medias, la reserva queda en `.reservations/` y se borra a mano.
