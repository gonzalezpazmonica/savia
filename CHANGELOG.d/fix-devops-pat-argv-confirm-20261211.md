---
version_bump: patch
section: Fixed
---

### Fixed

- `azdevops-queries.sh` y `probe-devops.sh` ya no ponen el PAT (en base64) en el argv de `curl`: la cabecera viaja por stdin (`curl -K -`). Auditoría Codex de bc04e00.
- `azdevops-queries.sh update` exige `--confirm` o confirmación interactiva (Rule 3); sin TTY y sin flag no escribe y sale con error.
