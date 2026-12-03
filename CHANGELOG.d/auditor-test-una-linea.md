---
version_bump: patch
section: Fixed
---
- Motor del auditor de tests (`scripts/test-auditor-engine.py`): los `@test` de una sola línea (`@test "x" { …; }`) y los de nombre con comillas internas ya se analizan; en main quedaban invisibles 381 tests en 87 ficheros, así que una aserción anulada en ellos no bloqueaba `ci-test-quality-gate.sh` (lección L8). El cuerpo en línea se recorre respetando comillas, `${…}` y `$(…)`, y se parte en `;` de primer nivel. El informe expone `units_analyzed`, y `tests/test-auditor-engine-una-linea.bats` comprueba en todo `tests/` que las unidades coinciden con `grep -c '^@test '`. Sin hallazgos nuevos ni cambios de puntuación: el gate sigue en verde sin tocar umbrales ni líneas base. Evidencia: `docs/evidence/test-auditor-una-linea.md`.
