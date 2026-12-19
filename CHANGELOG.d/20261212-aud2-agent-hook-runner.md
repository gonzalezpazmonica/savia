### Fixed

- El runner de hooks de agente ahora deniega por defecto cuando el agente expira o falla, y solo permite si se activa `SAVIA_AGENT_HOOK_FAIL_OPEN=true`. Una respuesta que no sea JSON válido con `decision` igual a `allow` o `deny` ya no se toma como permiso: se aplica la política configurada.
- `agent-wait-idle.sh` valida las duraciones, no duerme más del tiempo restante y no declara «idle» cuando el `--log` no existe.
- `agent-tick.sh` falla con error si no puede guardar su estado, en vez de anunciar un tick que no se registró.
- `agent-frontmatter-update.py` rechaza enlaces simbólicos y rutas fuera de `.opencode/agents`.
- El test que decía comprobar que el runner no escribe en el workspace ahora compara de verdad el log antes y después.
