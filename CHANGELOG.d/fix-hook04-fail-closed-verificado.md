---
version_bump: patch
section: Fixed
---

### Fixed

- **`scripts/hook-injection-audit.sh`**: HOOK-04 acepta `|| fail_closed …` solo si el propio hook define `fail_closed() {` antes de la llamada y toda definición acaba en `exit 1..255`, sin `return`, `exec` ni otro `exit`, y sin `unset` de la función; tampoco acepta `exit 256` ni un grupo `{ …; }` con `exit`/`return` previo. Una línea que silencia stderr más de una vez se marca aunque termine en un cierre válido. `action-review.sh` (sale con 0 en tiers 1/2) pasa a marcarse como MEDIUM; su arreglo va como parche aparte y, hasta aplicarlo, la auditoría de hooks reales da 1 hallazgo.
