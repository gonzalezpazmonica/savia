---
version_bump: patch
section: Security
---

### Security

- **Guiones y hooks con autoridad**: `operator-grant.sh`, `merge-sprint.sh`, `merge-sprint-policy.py`, `risk-tier.py`, `push-pr.sh`, `confidentiality-scan.sh` y los hooks `tdd-gate`, `agent-hook-premerge`, `prompt-hook-commit`, `stop-quality-gate`, `repeat-tool-guard`, `stop-dod-gate`, `dome_guard.py`, `contract-test-guard`, `project-isolation-gate` y `gitignore-whitelist-delta.py` dejan de obedecer las variables `GIT_*` heredadas al leer de git. Excepciones: `merge-sprint.sh` y `push-pr.sh` conservan la identidad de commit y el askpass, y `confidentiality-scan.sh` respeta el índice temporal del propio repositorio. `operator-grant.sh` además ignora `CDPATH`. Tests en `tests/test-git-env-autoridad-nucleo.bats` y `tests/test-git-env-autoridad-hooks.bats`.
