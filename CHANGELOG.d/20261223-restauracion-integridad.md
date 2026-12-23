### Fixed

- Modo viaje: si el paquete está truncado, vacío o no es válido, `savia-travel-init.sh` y `savia-travel.sh unpack` terminan con error, no anuncian éxito y no tocan lo que ya había en el destino. Si la extracción falla a mitad, avisan de que el destino puede estar incompleto. `savia-travel-init.sh` además ya no termina con error tras una extracción correcta.
- `backup.sh restore` falla si falta `MANIFEST.sha256` o si algún fichero no coincide, falta o sobra: nombra los afectados y conserva lo descifrado para rescatarlo. También falla si no puede descifrar la copia; si quedan datos parciales sin cifrar, dice dónde.
- Los backups anteriores guardaban en el manifiesto rutas del directorio temporal, por lo que ninguno verificaba; ahora se verifican y los nuevos usan rutas relativas. Ningún formato de `backup.sh` salió sin manifiesto.
- Los tests del modo viaje llaman al script real, con casos negativos de integridad y extracción.
