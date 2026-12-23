---
version_bump: patch
section: Fixed
---

### Fixed

- `agent-wait-idle.sh` valida las duraciones, no duerme más del tiempo restante y no declara «idle» cuando el `--log` no existe.
- `agent-tick.sh` falla con error si no puede guardar su estado, en vez de anunciar un tick que no se registró.
- `agent-frontmatter-update.py` rechaza enlaces simbólicos y rutas fuera de `.opencode/agents`.
- El test que decía comprobar que el runner no escribe en el workspace ahora compara de verdad el log antes y después.
