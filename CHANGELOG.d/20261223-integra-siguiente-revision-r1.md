---
version_bump: patch
section: Fixed
---

### Fixed

- `savia-runs.sh`, cerrojo sin `flock`: dos procesos podían tomarlo a la vez y se perdían escrituras, porque el `mkdir` de uutils 0.10.0 no es exclusivo. Ahora quien excluye es la creación con `noclobber` del fichero `pid`.
- `savia-runs.sh`, cerrojo sin `flock`: romper un huérfano ya no puede llevarse el cerrojo de un proceso vivo. Crear, soltar y romper el cerrojo se hace bajo un candado de kernel (`<lockdir>.guard`, vía `python3` y `fcntl`), y solo se suelta un cerrojo propio; donde no hay `fcntl` (Python nativo de Windows) el huérfano no se rompe solo y el error dice qué directorio borrar.
- El selector de estrategia acepta los niveles `heavy` y `mid` del catálogo de modelos.
- El test de la nota del rescate #1771 sigue comprobándola tras consolidar el CHANGELOG.
