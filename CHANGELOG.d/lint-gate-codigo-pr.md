---
version_bump: patch
section: Added
---
- Lint L7 de gates con código de la PR (`tests/lint_gate_codigo_pr.py`): por cada workflow de `pull_request`/`pull_request_target` lista los pasos `run:` que ejecutan `scripts/*` del checkout de la propia PR, con conteo de workflows, jobs y pasos analizados (invariante L8) y fallo cerrado (sale 2) ante YAML ilegible. Lista base congelada de main en `tests/baselines/lint-gate-codigo-pr.tsv` (32 pasos; columna `obligatorio` = `desconocido` porque el repo no trae fichero de reglas de rama). Test `tests/test-lint-gate-codigo-pr.bats` (17 casos): solo falla por hallazgos nuevos fuera de la lista base.
