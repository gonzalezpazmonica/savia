---
version_bump: patch
section: Added
---

### Added

- Canario temporal `control-epoch-canary.yml` del incidente H1: workflow mínimo con `pull_request_target` (opened, synchronize, reopened), `permissions: {}`, sin checkout ni secretos y un único paso `echo ok`. Discrimina si el `startup_failure` de `control-epoch-monotonic` viene de la plataforma o del fichero. Se retira al cerrar el incidente; `control-epoch.yml` no se toca.
