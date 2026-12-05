---
version_bump: patch
section: Fixed
---

### Fixed

- guards (revisión #1698 fusion5): sin `timeout` en los directorios de confianza (macOS sin coreutils) `savia_safe_path` define una función `timeout` de reserva y los hooks ya no leen stdin vacío y permiten; el gate de soberanía (bash y OpenCode) bloquea si el clasificador sale con código distinto de 0 o el decisor imprime ALLOW/WARN con código distinto de 0; la revisión Base64 tiene tope de bloques (20 000) en la ruta Python y en el plugin TS
