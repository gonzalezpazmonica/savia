---
version_bump: patch
section: Fixed
---

### Fixed

- Rescate de #1698 (solo lo ausente en main): nueve hooks de autoridad (`agent-git-discipline`, `block-branch-switch-dirty`, `block-commit-to-main`, `block-credential-leak`, `block-gitignored-references`, `block-infra-destructive`, `block-pat-file-write`, `memory-verified-gate`, `validate-bash-global`) fijan `savia_safe_path` y fallan cerrados sin jq de confianza; `savia_git_repo_state` y `timeout` de reserva en `lib/safe-env.sh`; la exención de destinos privados la decide git del propio repo (sin ignore global ni `GIT_*`), en los hooks bash y en el guard TS; tope de bloques Base64 en el gate de soberanía (bash y TS) y código de salida del clasificador y del decisor en el guard TS. Incluye los tests de la PR que siguen aplicando.
