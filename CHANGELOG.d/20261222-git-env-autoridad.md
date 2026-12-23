---
version_bump: patch
section: Security
---

- **`scripts/confidentiality-sign.sh`**: descarta las variables `GIT_*` heredadas antes de leer con git, así `verify` y `verify-main` se refieren siempre a su propio repositorio. Test en `tests/test-git-env-autoridad.bats`.

Revisión de la misma clase en el resto de guiones y hooks con autoridad. Las piezas del núcleo y los hooks van como parche pendiente de decisión de la operadora, no en esta rama.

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
| `scripts/approval-receipt.py` | recibo de aprobación | ya descarta `GIT_*` (lectura del código) | sin cambios |
| `scripts/f5-state.sh`, `scripts/savia-double-optin-check.sh` | no llaman a git | no reproducido | sin cambios |
| `.githooks/pre-commit` | índice y rama del commit en curso | git fija esas variables | sin cambios |
| `block-*`, `validate-bash-global`, `data-sovereignty-gate`, `memory-verified-gate` | decisión de bloqueo | los toca la PR #1838 | sin cambios, sin probar aquí |
| `project-isolation-gate` | raíz del workspace, solo sin las variables de proyecto | sin probar | sin cambios |
| `lib/mcp_effect_guard.py` | guard del `main` remoto | usa entorno propio (lectura del código) | sin cambios |
