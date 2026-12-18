---
version_bump: patch
section: Fixed
---

### Fixed

- Gate de envío SE-255 (revisión r2): `gate-pre-receive.sh` entra de verdad como 100755 en el commit (la ronda anterior dejó el cambio de modo solo en el índice); AC-7.14 lo mide sobre `git ls-tree HEAD`.
- `gate-init.sh` ya no aborta tras renombrar `origin` cuando hay varios `pushurl` (usa `--replace-all`) y guarda los previos en `savia.gate.pushurl` antes del rename; `gate-teardown.sh` los restaura en vez de borrarlos.
- RN-04 de SE-255 enmendada: ya no dice «exit 0 siempre».
