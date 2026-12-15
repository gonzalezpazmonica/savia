### Fixed

- `memvid-backup.py restore --overwrite` extrae a un directorio de staging y reemplaza cada fichero con `os.replace`: un hard link en el destino ya no trunca ni reescribe el inode compartido. Un destino existente que no sea fichero regular (symlink, dispositivo) se rechaza.
- `vault.sh restore` rechaza el remoto si hay enlaces simbólicos dentro de `profile/` o `instincts/` (antes solo se comprobaba que las carpetas raíz no lo fueran) y falla cerrado antes de mover nada.
