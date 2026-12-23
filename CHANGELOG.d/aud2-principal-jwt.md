---
version_bump: patch
section: Fixed
---

### Fixed

- La verificación del principal ya no da por buena cualquier identidad: exige una sesión actual identificable y registrada, y falla si no lo está.
- Los grants de autonomía solo se emiten y se aceptan a nombre de la operadora activa; `--grantor` ya no permite elegir otra identidad ni vale sin identidad activa.
- La base de claves de `jwt-mint.sh` (que guarda el secreto de firma) se crea con permisos 0600 en un directorio 0700 y se rechaza si está abierta a otros usuarios.
- El test de AC-3.2 de verify-principal ya no pasa solo por imprimir ART-16.
- `verify-principal.sh` ya no acepta «unknown» como sesión cuando `settings.local.json` está roto o no trae `session_id`.
- `jwt-mint.sh list` vuelve a devolver una lista vacía en un proyecto sin `.savia/`, el resto de órdenes dicen que el directorio no existe, y la comprobación de permisos funciona también en macOS.
- `jwt-mint.sh list|mint|revoke` ya no crean `api-keys.db` cuando falta (quedaba con el umask, 0644, y todo moría con «rota las claves»): `list` devuelve vacío y `mint`/`revoke` piden `init`.
