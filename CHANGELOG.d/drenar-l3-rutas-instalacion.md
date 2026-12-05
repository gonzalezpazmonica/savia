---
version_bump: patch
section: Security
---

### Security

- L3 (datos que acaban como programa de shell) en guiones de instalación: `install-savia-bridge-system.sh` y `setup-savia-remote.sh` resuelven el home con `getent passwd` en vez de `eval echo ~usuario` (el instalador del puente falla con mensaje si el usuario no tiene entrada); `savia-install.sh` llama a `savia-automations.sh create` con `env` y argumentos en vez de `bash -c` con `$ROOT` dentro, y cita la ruta de la línea de crontab para `sh`; el self-test de `overnight-sprint-state.sh` pasa la ruta del estado y el JSON por argumentos. `tests/test-l3-rutas-instalacion.bats` lo comprueba con usuarios, `logname`, `PROJECT_ROOT` y `TMPDIR` hostiles, sin instalar nada real.
