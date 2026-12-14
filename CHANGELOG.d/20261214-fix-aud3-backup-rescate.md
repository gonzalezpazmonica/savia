---
version_bump: patch
section: Fixed
---

### Fixed

- Las copias de seguridad ya no pueden anunciarse completas estando vacías o rotas: `backup.sh` rechaza passphrases vacías o distintas de la original, verifica el archivo cifrado antes de publicarlo, no rota copias anteriores si falla, y `restore` devuelve error con clave equivocada o con ficheros que no coinciden con el manifiesto. La subida a Nextcloud comprueba el código HTTP y la copia local se distingue de la remota.
- `vault.sh restore` clona primero, pide confirmación y aparta los originales en vez de borrarlos; `vault.sh export` falla si `tar` falla.
- `memvid-backup.py` deja los archivos con permisos 0600, no pisa ficheros en la restauración, rechaza directorios vacíos y enlaces como raíz, y `verify` contrasta con un `.sha256` escrito al empaquetar.
