---
version_bump: patch
section: Fixed
---

### Fixed

- Copias de seguridad y rescate (auditoría externa): `memvid-backup` cifra por defecto y exige `--allow-plaintext` para copias sin cifrar; su restauración ya no escribe fuera del destino ni pisa ficheros sin `--overwrite`, y la verificación rechaza copias vacías. `backup.sh now` y `vault export` fallan con código distinto de cero si no hay ficheros, falla el cifrado o la subida a Nextcloud devuelve un error HTTP. `vault restore` aparta los datos locales (`.bak-<fecha>`) en vez de borrarlos.
