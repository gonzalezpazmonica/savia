---
version_bump: patch
section: Fixed
---

### Fixed

- Personal Vault (`scripts/vault-ops.sh`): `sync` valida el destino efectivo de la publicación (`remote get-url --push`, con `pushurl` y `pushInsteadOf` aplicados) y ya no informa de un destino distinto del real; `init` solo marca el perfil como copiado (y solo entonces lo sustituye por el enlace) si la copia termina bien. Tests en `tests/test-personal-vault-hardening.bats`, que además deja de depender del checkout real y del estado global de `/tmp`.
