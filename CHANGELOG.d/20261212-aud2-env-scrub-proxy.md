---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de `credential-proxy.sh` y `env-scrub.sh`:
  - `credential-proxy.sh`: el proxy ya no entrega el PAT a cualquier destino. El ayudante de credenciales de git solo responde a `https` y a hosts autorizados (`CP_GIT_HOSTS`, por defecto `github.com`); `git-clone` rechaza antes de empezar una URL que no sea `https`, que lleve usuario o cuyo host no esté autorizado; `api-call azdo` exige `https` y un host de `CP_API_HOSTS` (por defecto `dev.azure.com`).
  - `env-scrub.sh`: `check` inspecciona el comando aunque el scrubber esté apagado; antes devolvía OK sin mirarlo.
  - `credential-proxy.sh`: el ayudante de git pasa el host a minúsculas antes de compararlo y las URL con puerto explícito se rechazan de entrada con un mensaje claro (antes pasaban la comprobación previa y el clon fallaba por autenticación sin explicación).
  - `scripts/block-pat-file-write.sh` acepta la entrada JSON del hook por stdin (con la ruta) y falla cerrado si es malformada o no trae ruta.
  - Tests: `tests/test-aud2-env-scrub-proxy.bats` (17 casos).
