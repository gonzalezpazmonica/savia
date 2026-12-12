---
version_bump: patch
section: Fixed
---

### Fixed

- La verificación del principal ya no da por buena cualquier identidad: exige una sesión actual identificable y registrada, y falla si no lo está.
- Los grants de autonomía solo se emiten y se aceptan a nombre de la operadora activa; `--grantor` ya no permite elegir otra identidad ni vale sin identidad activa.
- La base de claves de `jwt-mint.sh` (que guarda el secreto de firma) se crea con permisos 0600 en un directorio 0700 y se rechaza si está abierta a otros usuarios.
- El test de AC-3.2 de verify-principal ya no pasa solo por imprimir ART-16.
