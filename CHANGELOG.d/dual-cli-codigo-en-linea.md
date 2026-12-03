---
version_bump: patch
section: Fixed
---

### Fixed

- El gate de escritura de dual-cli y de OpenCode ya no deja pasar código en línea de otros intérpretes (`python -c`, `node -e`, `perl -e`, `ruby -e`, `php -r`, programas de `awk`, código por la entrada estándar, `sh -c` con cadena dinámica o con argumentos posicionales): si no puede leer lo que escribe, deniega. Las órdenes que ejecutan un fichero o un módulo (`python3 script.py`, `python3 -m pytest`) siguen pasando. Efecto colateral: `awk` con programa en línea también se deniega en las sesiones con el gate activo.
