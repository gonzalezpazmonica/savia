---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de los generadores del núcleo (critical-facts, savia-core y el control de datos personales del arranque). Siete hallazgos cerrados, con tests nuevos en `tests/test-aud3-generadores-nucleo.bats`.
  - El control de datos personales del clon limpio ahora recorre también lo que importa `docs/critical-facts.md` y reconoce las referencias `@ruta` escritas en mitad de una frase, igual que el medidor de contexto. Antes una ruta personal en una nota anidada pasaba sin aviso.
  - `generate-savia-core.py` rechaza una región con el cierre duplicado o antes de la apertura (antes dejaba 1 de 6 reglas sin avisar) y no escribe a través de un enlace simbólico; reemplaza el fichero de forma atómica.
  - `generate-critical-facts.sh` exige un único marcador de inicio y otro de fin, cada uno en su línea, y comprueba cada operación: sin fichero de entrada, sin marcador de fin o sin permiso de escritura falla en vez de dejar un documento vacío o anunciar un éxito falso.
  - El tope de tokens falla (no da éxito) si falta `awk` o `wc`, y lee un límite como `08` en decimal. El control de datos personales falla si falta `sed` o `grep` o si `grep` da error.
