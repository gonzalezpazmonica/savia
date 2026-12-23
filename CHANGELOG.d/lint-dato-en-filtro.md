---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-dato-en-filtro.sh`: lint de las clases L4 (dato interpolado en el programa de `sed "s/…/$x/"`, `awk "…$x…"` o `jq "…$x…"`) y L5 (JSON montado con `printf '{…%s…}'` o `echo "{…$x…}"`) en `scripts/`, `.claude/hooks/` y `projects/*/scripts`. Una línea `fichero:línea:clase:texto` por hallazgo nuevo, conteo de ficheros analizados (L8) y salida 0/1/2. Los 321 hallazgos de main quedan congelados en `scripts/lint-dato-en-filtro.baseline` (L4-sed 65, L4-awk 13, L4-jq 22, L5-echo 76, L5-printf 145; incluye `merge-sprint.sh`); una entrada que ya no casa da aviso, no fallo. Tests en `tests/test-lint-dato-en-filtro.bats`. Rescatado de la #1707 (rama nueva, baseline regenerada contra main).
- En un repo git el lint solo mira lo versionado: lo no versionado o ignorado (proyectos privados) no se analiza ni se copia a la lista base pública, y el resultado es el mismo en cualquier máquina. Un script versionado que se ha borrado sin commitear se salta en vez de dar error; uno presente pero ilegible sigue saliendo 2. Si no puede cotejar con la lista base sale 2 en vez de 0. La ayuda (`--help`) lista lo que no detecta, para que un 0 no se lea como «no hay casos». La ruta de cada fichero llega al detector por el entorno, no con `awk -v`, así que una barra invertida en el nombre no se interpreta ni rompe la lista base; y todos los temporales se borran con un solo `trap` registrado antes del primero, de modo que una señal a mitad no deja huérfanos.

### Fixed

- Sonora, `primer-arranque-mac.sh`: el saneado del informe (quitar la carpeta personal, el usuario y el nombre del equipo) ya no mete esos datos en un programa de `sed`; los sustituye como texto literal con `awk`, que los lee del entorno. Mismo resultado, y una carpeta personal vacía ya no rompe el saneado.
