---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/spec-lifecycle.sh` rechaza specs que sean un symlink o cuya ruta contenga segmentos `..`, antes de leer o escribir nada. Se integran los 8 tests independientes de Codex (`tests/codex/test-spec-lifecycle-codex.bats`) como criterio; los casos de firma y transiciones los cubren los commits apilados de la rama aud6-spec-ciclo-vida.
- Confinamiento por ruta canónica: symlinks en directorios intermedios que salgan de propuestas se rechazan (P1 Codex).
