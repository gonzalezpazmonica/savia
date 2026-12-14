---
version_bump: patch
section: Fixed
---

### Fixed

- Los guards de modo solo lectura, de efectos MCP, de alcance y de trabajos protegidos dejan de fallar abiertos: el modo solo lectura ya no deja pasar una orden encadenada tras una consulta permitida ni una entrada ilegible, el prefijo `MCP__` en mayúsculas no esquiva el guard de merges, el guard de Court cuenta los ficheros nuevos sin seguimiento y bloquea si git falla, y los trabajos protegidos se deniegan en contexto autónomo si falta su lista. Los arreglos de los hooks y del matcher de `MultiEdit` van como parche aparte.
