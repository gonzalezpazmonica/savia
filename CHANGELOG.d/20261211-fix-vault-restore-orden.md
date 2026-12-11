---
version_bump: patch
section: Fixed
---

### Fixed

- `vault-restore` (`scripts/vault-ops.sh`, auditoría externa de Codex, P1): borraba perfil e `instincts` locales antes de comprobar que podía reemplazarlos. Ahora clona a un temporal y solo lo coloca si trae `profile/` e `instincts/` (un clon inválido se retira y no bloquea el reintento), aparta los originales a `<vault>.restore-bak.<pid>/` (fuera del repo, se informa la ruta) y crea los enlaces. Si falla cualquier paso se deshace todo, incluido el perfil ya enlazado, y un enlace previo en el destino nunca se borra.
