---
version_bump: patch
section: Fixed
---

### Fixed

- Backups y cron sin éxito falso (auditoría aud4): `vaults-backup-cron.sh` falla si falta una cúpula requerida (se declaran opcionales con `SAVIA_BACKUP_OPTIONAL_DOMES`) y `--verify` cuenta NONE como fallo; `backup.sh` exige HTTP 2xx en WebDAV y comprueba `tar|openssl` sin dejar `.enc` parcial; `memory-backup-pm.sh` no rota backups si el empaquetado falla, exige manifiesto con entradas al restaurar, ya no lista el manifiesto a sí mismo y restaura los backups antiguos que sí lo hacían.
