---
version_bump: patch
section: Security
---

- **`scripts/confidentiality-sign.sh`**: descarta las variables `GIT_*` y `CDPATH` heredadas y lee desde su propia raíz, no desde el directorio actual. Así `verify` y `verify-main` se refieren siempre a su propio repositorio; `verify-main` solo consulta otro si se le indica con `--repo` o `SAVIA_GH_REPO`. El servidor de la API lo sigue decidiendo la configuración de `gh` (por ejemplo `GH_HOST`). Test en `tests/test-git-env-autoridad.bats`.

Revisión de la misma clase en otros guiones y hooks con autoridad (los de la tabla; no es un inventario completo). Las piezas del núcleo y los hooks no van en esta rama: quedan pendientes de la operadora, con parche preparado o, donde se indica, todavía sin él. Las filas «pendiente, sin parche» marcadas «reproducido» se reproducen en `tests/test-git-env-autoridad.bats` (casos `pendiente:`), que fijan el comportamiento actual y fallan cuando el hook se corrija; las marcadas «reproducido fuera de la rama» no tienen test versionado.

| Pieza | Qué lee con git | Resultado | Estado |
|---|---|---|---|
| `scripts/confidentiality-sign.sh` | commit y árbol verificados | reproducido | corregido en la rama |
| `scripts/operator-grant.sh` | firmantes e identidad del repositorio | reproducido | parche |
| `scripts/merge-sprint.sh` | política de la rama base | reproducido | parche |
| `scripts/merge-sprint-policy.py` | identidad del remoto | reproducido | parche |
| `scripts/risk-tier.py` | lista de derivados | reproducido | parche |
| `scripts/push-pr.sh` | rama sobre la que actúa | reproducido | parche |
| `scripts/confidentiality-scan.sh` | diff escaneado | reproducido | parche |
| `.claude/hooks`: `tdd-gate`, `agent-hook-premerge`, `prompt-hook-commit`, `stop-quality-gate`, `repeat-tool-guard`, `stop-dod-gate`, `lib/dome_guard.py` | decisión de bloqueo | reproducido | parche |
| `.claude/hooks/contract-test-guard.sh` | rama y mensaje del último commit | reproducido | pendiente, sin parche |
| `.claude/hooks/block-project-whitelist.sh` | simulación de lo que queda ignorado | reproducido | pendiente, sin parche |
| `.claude/hooks/project-isolation-gate.sh` | raíz del workspace, solo sin las variables de proyecto | reproducido | pendiente, sin parche |
| `.claude/hooks/pre-commit-no-new-features.sh` (no registrado en `settings.json`) | rama, índice y árbol de `origin/main` | reproducido fuera de la rama | pendiente, sin parche |
| `.claude/hooks/subagent-audience-filter.sh` (registrado; no bloquea) | raíz donde lee el grafo y escribe su registro, solo sin las variables de proyecto | reproducido fuera de la rama | pendiente, sin parche |
| `scripts/approval-receipt.py` | recibo de aprobación | ya descarta `GIT_*` (lectura del código) | sin cambios |
| `scripts/f5-state.sh`, `scripts/savia-double-optin-check.sh` | no llaman a git | no reproducido | sin cambios |
| `.githooks/pre-commit` | índice y rama del commit en curso | lee el repositorio en el que git está commiteando (lectura del código) | sin cambios |
| `.claude/hooks`: `block-branch-switch-dirty`, `block-commit-to-main`, `block-credential-leak`, `block-gitignored-references`, `block-infra-destructive`, `block-pat-file-write`, `block-sensitive-tracking`, `validate-bash-global`, `data-sovereignty-gate`, `memory-verified-gate` | decisión de bloqueo | los toca la PR #1838 | sin cambios, sin probar aquí |
| `.claude/hooks/block-force-push.sh` | no llama a git (lectura del código) | no aplica | sin cambios |
| `.claude/hooks/scope-guard.sh` (hook Stop; en modo court rechaza con salida 1) | raíz donde busca `.review.crc` | reproducido fuera de la rama | pendiente, sin parche |
| `.claude/hooks`: `pre-commit-review`, `savia-budget-guard` | solo avisan, no bloquean (lectura del código) | no aplica | sin cambios |
| `lib/mcp_effect_guard.py` | guard del `main` remoto | usa entorno propio (lectura del código) | sin cambios |
