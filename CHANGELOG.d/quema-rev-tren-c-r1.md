---
version_bump: patch
section: Fixed
---

### Fixed

- La firma de aprobación de specs ya no hereda `GIT_*` del llamante: con `GIT_DIR` o `GIT_COMMON_DIR` de otro repositorio se aceptaba la lista de firmantes de ese repositorio.
- El guard de ficheros PAT decide la exención solo con el ignore del propio repositorio: un ignore global o `GIT_CONFIG_*` ya no hacen pasar por privado un fichero versionable.
- El mismo guard ya no interpola una variable en su programa `sed`, y la lista base del lint pierde tres entradas que ya no casaban.
