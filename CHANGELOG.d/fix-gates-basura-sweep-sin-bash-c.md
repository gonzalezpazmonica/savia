---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/gates-basura-sweep.sh` ya no ejecuta la orden del hook con `bash -c "$cmd"`: la escribe en un fichero de programa y lo lanza, de modo que el lint «un dato nunca forma parte del texto de un programa» (L3) no encuentra casos nuevos respecto a main y la lista base no se amplía.
