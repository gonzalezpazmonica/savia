### Arreglos de la auditoría externa de los hooks de fuga de credenciales

- Escribir o editar un fichero con una credencial dentro del contenido ahora se bloquea (antes solo se miraba la ruta).
- Los comandos que parten el token con comillas o lo esconden en base64 también se detectan.
- Si el hook de rutas no puede leer la entrada (JSON roto o falta `jq`), bloquea en vez de dejar pasar.
- Las excepciones de `tests/` y `docs/` valen solo para esas carpetas en la raíz; `scripts/tests/pat.txt` o `scripts/test-pat.txt` ya no se libran.
- Un enlace simbólico a un fichero de credenciales se juzga por su destino.
- El guard de seguimiento sensible se registra en `settings.json` y falla cerrado sin `jq`.
- El detector de credenciales de órdenes rechaza entrada que no sea JSON.
