### Fixed

- Modo viaje: si el paquete está truncado o no es válido, `savia-travel-init.sh` y `savia-travel.sh unpack` terminan con error, no anuncian éxito y no tocan lo que ya había en el destino. `savia-travel-init.sh` además ya no termina con error tras una extracción correcta.
- `backup.sh restore` falla si falta `MANIFEST.sha256`, si algún fichero no coincide, falta o sobra, o si la passphrase es incorrecta. Nombra los ficheros afectados y conserva lo descifrado para rescatarlo.
- Los backups anteriores guardaban en el manifiesto rutas del directorio temporal, por lo que ninguno verificaba; ahora se verifican y los nuevos usan rutas relativas. Ningún formato de `backup.sh` salió sin manifiesto.
- Los tests del modo viaje llaman al script real, con casos negativos de integridad y extracción.
