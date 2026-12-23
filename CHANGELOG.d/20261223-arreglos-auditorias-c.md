### Fixed

- `hashline-edit.sh` verifica el ancla otra vez bajo el cerrojo de escritura, ancla el bloque completo y no sigue enlaces simbólicos.
- `tabular-summarize.sh` devuelve un único error y código distinto de cero si falla el perfilado; `tabular-profile.py` lee solo la muestra pedida de un CSV y rechaza JSON de más de 100 MiB.
- `backup.sh now` falla si no hay nada que respaldar y `memvid-backup.py verify` rechaza un archivo sin miembros.
- `savia-watchdog.sh` guarda estado y log en `~/.savia/watchdog` (0700).
- `check-daemon-auth.sh` exige JSON válido y no da por sano un daemon sin `pid` o cuyo `pid` ya no existe.
- `backup.sh restore` falla si el manifiesto falta, está mal formado o no coincide con los ficheros; el manifiesto nuevo usa rutas relativas.
