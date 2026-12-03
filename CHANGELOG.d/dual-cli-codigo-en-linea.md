---
version_bump: patch
section: Fixed
---

### Fixed

- El gate de escritura de dual-cli y de OpenCode ya no deja pasar código en línea de otros intérpretes (`python -c`, `node -e`, `perl -e`, `ruby -e`, `php -r`, programas de `awk`, `sh -c` con cadena dinámica o con argumentos posicionales). Tras la revisión independiente también deniega: una opción «inofensiva» seguida de código (`perl -c -e '…'`, `node --version -e '…'`), opciones que cargan código o una URL `data:` (`perl -M…`, `node --import`, `-r`), programas leídos de la entrada estándar (`/dev/stdin`, `/dev/fd/N`, `/proc/*/fd/N`, `python -i`, `python -m code|pdb|timeit|runpy`), una orden cuyo nombre es una variable o una sustitución (`$PY -c …`), `busybox APPLET …`, `deno eval`/`deno repl` y `xargs -I{} sh -c 'touch {}'`. Las órdenes que ejecutan un fichero o un módulo (`python3 script.py`, `python3 -m pytest`, `perl -Mstrict script.pl`, `node -r ./setup.js app.js`) siguen pasando. Efecto colateral: `awk` con programa en línea y una orden con nombre dinámico también se deniegan en las sesiones con el gate activo.
- Lo que el gate no cubre, y queda escrito en la cabecera de `shell_targets.py`: intérpretes fuera de la tabla (`pwsh -c`, `fish -c`, `Rscript -e`, `osascript -e`, `tclsh`, `vim -c`, `git -c core.pager=…`, `sed s///e`), lo que escribe un fichero de script o un módulo, otros envoltorios que sustituyen texto al ejecutar y la suplantación por `PATH` o alias. Eso pasa mientras no se vea un destino de escritura en el texto.
