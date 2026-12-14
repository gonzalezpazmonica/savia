---
version_bump: patch
section: Fixed
---

### Fixed

- Las copias de seguridad ya no pueden anunciarse completas estando vacías o rotas: `backup.sh` rechaza passphrases vacías o distintas de la original, verifica el archivo cifrado antes de publicarlo, no rota copias anteriores si falla, y `restore` devuelve error con clave equivocada o con ficheros que no coinciden con el manifiesto. La subida a Nextcloud comprueba el código HTTP y la copia local se distingue de la remota.
- `vault.sh restore` clona primero, pide confirmación y aparta los originales en vez de borrarlos; `vault.sh export` falla si `tar` falla.
- `memvid-backup.py` deja los archivos con permisos 0600, no pisa ficheros en la restauración, rechaza directorios vacíos y enlaces como raíz, y `verify` contrasta con un `.sha256` escrito al empaquetar. `pack` declara `encrypted: false` con un aviso; el SKILL documenta el sidecar y la migración de archivos antiguos.

### Diferido (requiere decisión de diseño)

- Archivos de memvid sin cifrar: solo 0600. Opciones: openssl como `backup.sh` (sin dependencias) o `age` (claves, nueva dependencia). No se elige sin decisión de la operadora.
- `vault.sh restore` no importa el export cifrado sin conexión (`vault.sh export`): solo restaura desde un remoto git. Opciones: subcomando `import` con la misma passphrase, o documentar el descifrado manual.
