---
version_bump: minor
section: Added
---
- `scripts/ci-failure-tracker.sh`: `record <pr>` guarda, por cada job en rojo del último run, la evidencia leída del log en el momento (SHA probado, run, enlace, job, paso, primera aserción fallida y orden de reproducción local; para BATS, la primera `not ok` con su bloque `# (in test file …)` y `bats <fichero> -f '<nombre>'` con las variables de entorno del paso, sin secretos). Si el log no se puede leer queda `evidencia: ausente` con el motivo. Va a `output/ci-failures.jsonl`, aparte de `ci-runs.jsonl`, para no alterar `health`/`top`. Nuevo `last <pr>` imprime el informe para la siguiente sesión. Tests con fixtures sin red en `tests/fixtures/ci-failure-tracker/`.
