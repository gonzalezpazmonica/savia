---
version_bump: patch
section: Fixed
---

### Fixed

- App Android, `UpdateRepositoryImpl` (auditoría externa de Codex, P1): el `filename` de la actualización venía del servidor y se usaba tal cual en `File(updateDir, filename)`, de modo que `../../shared_prefs/…` truncaba un fichero fuera de `updates/`. Ahora solo se acepta un nombre base (sin separadores, `..` ni NUL), `checkForUpdate` descarta la actualización si no lo cumple y `downloadUpdate` resuelve la ruta canónica y exige que quede dentro de `updates/` antes de abrir el fichero.
