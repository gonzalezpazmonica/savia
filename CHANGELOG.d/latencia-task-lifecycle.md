---
version_bump: patch
section: Fixed
---

### Fixed

- Main volvió a verde en el control de latencia de hooks. `task-lifecycle.sh` llegó a 204 ms con un tope de 200 en una ejecución de CI que fue un 37 % más lenta en conjunto. Con la entrada del banco (un evento Bash, sin `hook_event_name`) cargaba `savia-env.sh`, lanzaba cinco `jq`, escribía una línea vacía en el registro y emitía telemetría. Ahora sale sin abrir ningún proceso cuando no hay evento que registrar: en local baja de 115 a 9 ms. `otel-emit.sh` ya no arranca `python3` solo para recortar el id de sesión, lo que abarata los 15 sitios que lo llaman (`subagent-lifecycle.sh` baja de 111 a 98 ms). El tope del control no cambia.
