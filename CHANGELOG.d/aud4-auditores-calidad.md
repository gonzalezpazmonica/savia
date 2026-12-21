---
version_bump: patch
section: Fixed
---

### Fixed

- Auditores de calidad (auditoría externa 2026-12-15): el motor de tests marca V4 (@test sin ninguna sentencia que pueda fallar) y no certifica el fichero; `audit-all-bats.sh` falla si un auditor falla, devuelve basura o no hay `.bats`; `audit-context-budget.sh` falla sin fuente, vacía o con ficheros sin metadata; `audit-mcp-templates.sh` falla sin plantillas; `audit-test-quality.sh` ya no cuenta como test real un `.bats` sin aserciones.
- Ronda 3 (HOLD de Codex): `audit-test-quality.sh` cuenta como vacío todo lo que el motor marca (V1, V2, V4) y un solo test vacío descalifica el fichero; `audit-all-bats.sh` falla si no puede escribir los resultados por fichero ni el informe (disco lleno).
