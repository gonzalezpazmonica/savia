# Lista base del lint de gates con código de la PR: motivos

Lista: `tests/baselines/lint-gate-codigo-pr.tsv`. Lint: `tests/lint_gate_codigo_pr.py`.
El formato de la lista no admite un motivo por renglón, así que va aquí.

## Altas del 2026-12-24 (16 pasos)

Revisados y aceptados por decisión de la operadora (2026-12-24). En el momento de la revisión, los tres
jobs se disparaban con `pull_request`, con `contents: read`, sin secretos y sin credenciales persistidas,
y no eran checks obligatorios declarados por `ci.yml`. Los pasos ejecutan guiones de la PR porque su
función es probar lo que la PR trae.

| Workflow | Job | Paso | Guion | Motivo |
|---|---|---|---|---|
| bats-sombra.yml | plan | Generate BATS dependency map | ci-bats-deps.sh | Paridad de la sombra con `BATS Hook Tests` |
| bats-sombra.yml | plan | Select BATS tests based on changes | ci-select-bats.sh | Misma selección de suites que la CI |
| bats-sombra.yml | grupo | Generate derived artifacts (SE-501) | derived.sh | Los derivados de la PR son la entrada de sus pruebas |
| bats-sombra.yml | grupo | Derived generation verified (SE-501) | derived.sh | Verifica el generador que trae la PR |
| bats-sombra.yml | grupo | Agent permission levels gate | validate-agent-permissions.sh | Paridad con el paso de `BATS Hook Tests` |
| bats-sombra.yml | grupo | Generated artifacts fresh | validate-ci-local.sh | Paridad con el paso de `BATS Hook Tests` |
| bats-sombra.yml | grupo | Generate BATS dependency map | ci-bats-deps.sh | Las suites dinámicas necesitan el mapa |
| bats-sombra.yml | grupo | Run test quality audit | audit-test-quality.sh | Audita las pruebas de la PR |
| bats-sombra.yml | grupo | Gate: Test Quality (SPEC-055 — all tests >= 80) | ci-test-quality-gate.sh | Paridad con el paso de `BATS Hook Tests` |
| bats-sombra.yml | grupo | Run coverage report | coverage-report.sh | Informe sobre el árbol de la PR |
| bats-sombra.yml | grupo | Run security scan | security-scan.sh | Paridad con el paso de `BATS Hook Tests` |
| bats-sombra.yml | grupo | Run vulnerability scan | vuln-scan.sh | Paridad con el paso de `BATS Hook Tests` |
| bats-sombra.yml | grupo | Run extended CI checks | ci-extended-checks.sh | Paridad con el paso de `BATS Hook Tests` |
| ci.yml | browser-chromium | Run Chromium suite without skips | ci-run-suites.sh | Lanzador de las suites de la PR |
| sonora-tests.yml | backend | Backend tests | sonora-tests.sh | Lanzador de las pruebas de Sonora de la PR |
| sonora-tests.yml | frontend | Frontend tests and typecheck | sonora-tests.sh | Lanzador de las pruebas de Sonora de la PR |

## Alcance de la revisión

La lista identifica cada entrada por workflow, job, nombre del paso y guion. No guarda el contenido del
paso ni los permisos o secretos del job: cambiar cualquiera de ellos no reabre la entrada. Esa parte la
cubre la revisión humana del diff, no este lint.
