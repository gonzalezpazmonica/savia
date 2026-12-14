---
version_bump: patch
section: Fixed
---

### Fixed

- Pruebas nuevas (tests/test-merge-sprint-auditoria3.bats) para los fallos de la tercera auditoría externa de las fusiones: un check obligatorio cancelado o con estado desconocido ya no cuenta como verde, la CI de main recorre todas las páginas y trata `stale` y `action_required` como roja, un HOLD registrado mientras se espera la CI impide la fusión y la atribución de Codex no se rebautiza como humana. El arreglo de `scripts/merge-sprint.sh` (zona protegida) queda como parche para que lo aplique la orquestadora; hasta entonces ocho de las diez pruebas fallan a propósito.
