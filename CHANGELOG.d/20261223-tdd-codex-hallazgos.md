---
version_bump: patch
section: Fixed
---

### Fixed

- El servidor WiFi de ZeroClaw ejecutaba una orden aunque la petición trajera `Content-Length` dos veces con valores distintos. Ahora esa petición se cierra sin ejecutar nada.
- Entran en `tests/` tres suites independientes escritas por Codex (profundidad y relevo, WiFi de ZeroClaw y frontmatter de cúpulas de proyecto). La de cúpulas cubre que una nota N1 escrita a través de un enlace simbólico se rechace.
- Este cambio toca un hook de seguridad: `vault-frontmatter-gate.sh` ahora valida la ruta escrita y la resuelta, y bloquea si no puede resolver la ruta. Pide revisión humana (tier 4).
- ZeroClaw WiFi solo ejecuta `POST /cmd` si la petición declara un `Content-Length` válido, y recorta el cuerpo a esa longitud.
- Una petición sin token con un byte que no es UTF-8 podía dejar sin servicio el WiFi de ZeroClaw: MicroPython lanza un error donde CPython lo ignora. Ahora esa conexión no ejecuta nada y se cierra al vencer el plazo, y cualquier error al procesar una conexión la cierra sin afectar a las demás. Probado en CPython con un doble que imita ese error, no en la placa.
- `push-pr.sh` pide a git los mensajes en inglés para reconocer el rechazo por historia divergente también en equipos en otro idioma.
- Pendiente aparte: `savia-runs.sh` con el cerrojo de respaldo (`mkdir`) tiene una carrera anterior a este cambio; su test no entra aquí.
