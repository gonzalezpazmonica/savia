---
version_bump: patch
section: Fixed
---

### Fixed

- Pruebas nuevas (tests/test-merge-sprint-auditoria3.bats) para los fallos de la tercera auditoría externa de las fusiones: un check obligatorio cancelado o con estado desconocido ya no cuenta como verde, la CI de main recorre todas las páginas y trata `stale` y `action_required` como roja, un HOLD registrado mientras se espera la CI impide la fusión y la atribución de Codex no se rebautiza como humana. El arreglo de `scripts/merge-sprint.sh` (zona protegida) queda como parche para que lo aplique la orquestadora; hasta entonces fallan a propósito las pruebas que cubren los arreglos pendientes (las positivas pasan con y sin parche). La prueba de atribución ahora fusiona una PR tier 4 con recibo de Codex y lee `third_party` del ledger, y la 7e fija que `skipped` y `neutral` en main siguen siendo verdes. Tres pruebas más (7f, 7g, 7h) cubren un check-run de main en `in_progress` o `queued` que ya trae conclusión (debe quedar pendiente) y `startup_failure` (debe parar el sprint). Esta rama solo es fusionable junto con el parche `merge-sprint-auditoria3-fusiones.patch` aplicado en la misma PR.
