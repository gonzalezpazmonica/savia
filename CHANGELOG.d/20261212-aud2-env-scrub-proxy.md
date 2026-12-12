---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de `credential-proxy.sh` y `env-scrub.sh`:
  - `credential-proxy.sh`: el proxy ya no entrega el PAT a cualquier destino. El ayudante de credenciales de git solo responde a `https` y a hosts autorizados (`CP_GIT_HOSTS`, por defecto `github.com`); `git-clone` rechaza antes de empezar una URL que no sea `https`, que lleve usuario o cuyo host no esté autorizado; `api-call azdo` exige `https` y un host de `CP_API_HOSTS` (por defecto `dev.azure.com`).
  - `env-scrub.sh`: `check` inspecciona el comando aunque el scrubber esté apagado; antes devolvía OK sin mirarlo.
  - `block-pat-file-write.sh`: pendiente del parche `aud2-env-scrub-proxy-block-pat.patch` (el guard de rutas PAT impide editar ese fichero): entrada JSON por stdin con ruta, fallo cerrado si está malformada o no trae ruta.
  - Tests: `tests/test-aud2-env-scrub-proxy.bats` (17 casos).
