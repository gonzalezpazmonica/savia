---
version_bump: patch
section: Fixed
---

### Fixed

- **`scripts/hook-injection-audit.sh`**: HOOK-04 acepta `|| fail_closed …` solo si el propio hook define `fail_closed() {` antes de la llamada y toda definición acaba en `exit 1..255`, sin `return` ni otro `exit`; tampoco acepta `exit 256` ni un grupo `{ …; }` con `exit`/`return` previo. `action-review.sh` (sale con 0 en tiers 1/2) pasa a marcarse como MEDIUM; su arreglo va como parche aparte y, hasta aplicarlo, la auditoría de hooks reales da 1 hallazgo.
