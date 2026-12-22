---
version_bump: patch
section: Fixed
---

### Fixed

- Los guiones de checkpoints y recuperación ya no pueden tocar ficheros fuera de su carpeta: descartar una sesión de desarrollo, restaurar una copia de configuración y crear o actualizar un checkpoint rechazan identificadores con `..` o barras, y la restauración de configuración comprueba que el contenido de la copia coincide con la huella de su nombre y que el destino no sea un enlace simbólico.
- Restaurar un checkpoint recupera exactamente el stash guardado (no el último que haya, que puede ser de otro trabajo), y guardar sin cambios ya no dice «guardado». Los fallos de copia, escritura y Python dejan de anunciarse como éxito.
- Restaurar la copia de configuración más antigua con el cupo lleno ya no la borra antes de copiarla, y guardar un checkpoint con una descripción de varias líneas o con espacios al final ya no dice que no se creó.
- La auditoría de hooks reconoce también como silenciado el `/dev/null` entre comillas y la salida de errores cerrada (`2>&-`).
- Los metadatos del checkpoint de `restore-checkpoint.sh` se pueden mover con `SAVIA_CHECKPOINT_FILE` (por defecto, `$XDG_STATE_HOME/savia/checkpoint.json`, o `~/.local/state/savia/checkpoint.json`, un fichero por usuario; ya no la ruta global `/tmp/savia-checkpoint.json`); los tests ya no tocan el fichero real.
- El volcado de salidas largas (`spill-save.sh`) crea el fichero relativo al directorio ya abierto, sin seguir enlaces, para cerrar la carrera entre la comprobación y la escritura.
- El volcado de salidas largas ahora falla cerrado: si el directorio de sesión ya existe y no se puede fijar a permisos 0700 (por ejemplo, es de otro usuario), no escribe nada y devuelve error; antes ignoraba ese fallo.
- El hook de copia previa de configuración (`config-snapshot-hook.sh`) avisa por stderr cuando la edición queda sin respaldo; sigue sin bloquear (exit 0).
- El escaneo de secretos de `savia-hub-sync.sh push` lista lo que se va a confirmar con separador NUL, así que ya no se salta los nombres con espacios o caracteres no ASCII; una ruta que no se puede leer bloquea el envío (exit 9).
