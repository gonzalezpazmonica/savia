---
version_bump: patch
section: Fixed
---

### Fixed

- Pruebas nuevas (tests/test-merge-sprint-auditoria3.bats) para los fallos de la tercera auditoría externa de las fusiones: un check obligatorio cancelado o con estado desconocido ya no cuenta como verde, la CI de main recorre todas las páginas y trata `stale` y `action_required` como roja, un HOLD registrado mientras se espera la CI impide la fusión y la atribución de Codex no se rebautiza como humana. El arreglo de `scripts/merge-sprint.sh` (zona protegida) queda como parche para que lo aplique la orquestadora; hasta entonces ocho de las once pruebas fallan a propósito (la 6d, la 7d y la 7e son positivas y pasan con y sin parche). La prueba de atribución ahora fusiona una PR tier 4 con recibo de Codex y lee `third_party` del ledger, y la 7e fija que `skipped` y `neutral` en main siguen siendo verdes. Esta rama solo es fusionable junto con el parche `merge-sprint-auditoria3-fusiones.patch` aplicado en la misma PR.
