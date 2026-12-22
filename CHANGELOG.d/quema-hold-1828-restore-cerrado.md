### Fixed

- `config-snapshot.sh restore` solo escribe dentro del proyecto actual (`CLAUDE_PROJECT_DIR`, raíz git o directorio actual) o en las configuraciones vigiladas de `$HOME`; un `.path` alterado ya no alcanza la configuración de otro directorio. Para restaurar la de otro proyecto hay que ejecutarlo desde él.
- `restore-checkpoint.sh restore` falla sin restaurar ni borrar nada si el registro falta, está malformado o no trae un `stash_sha` válido. Tras restaurar un checkpoint, los anteriores se aplican a mano (`list` y `git stash apply`).
- HOOK-04 reconoce también `>&/dev/null` como silencio de stderr.
- `config-snapshot.sh restore` y `checkpoint.sh init|update` sustituyen el fichero con un temporal y `rename`: un hardlink en el destino ya no propaga la escritura fuera. `restore` sigue rechazando destinos de solo lectura.
