---
version_bump: patch
section: Fixed
---

### Fixed

- `install.sh`, `scripts/install-watchdog.sh` y `zeroclaw/install-daemon.sh` renderizan la unidad systemd con `scripts/lib/render-unit.sh`: sustituyen el marcador `/home/savia` (también en `install.sh`, que antes la copiaba tal cual), escapan `|` y `&` y abortan si el home del usuario sale vacío.
- Check 9 del escáner y el test de rutas fijas comparten la lista de usuarios genéricos y documentan que en CI (usuario `runner`) no actúan.
