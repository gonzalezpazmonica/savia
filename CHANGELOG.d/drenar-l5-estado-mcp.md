---
version_bump: patch
section: Security
---

### Security

- L5 en tres productores de estado y protocolo: el JSON ya no se arma con `printf` y comillas, sino con `jq --arg`/`--argjson`.
  - `scripts/savia-memory-mcp-stdio.sh`: el `id` de la petición se valida según JSON-RPC 2.0 (cadena, número o null; otro tipo → -32600 con id null) y se reenvía codificado; una línea que no es JSON responde -32700. Un `id` como `1,"result":{…}` ya no inyecta un resultado y los mensajes de error con comillas salen intactos.
  - `scripts/session-state-machine.sh`: `state.json` y `transitions.jsonl` codifican el id de sesión; las lecturas de estado pasan la ruta a Python por argv en vez de interpolarla en el código.
  - `scripts/auto-loop-gate.sh`: un `SAVIA_LOOP_CONTEXT` con comillas ya no cambia `decision` ni `max_iterations`; `max_iterations` solo entra como entero.
- Salidas idénticas byte a byte para las entradas normales. Test nuevo: `tests/test-estado-mcp-json-codificado.bats`.
