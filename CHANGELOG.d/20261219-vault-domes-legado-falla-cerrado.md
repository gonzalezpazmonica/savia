---
version_bump: patch
section: Fixed
---

### Fixed

- `vault_domes` y el resto de tools de SaviaVaults fallan cerrado en modo legado (registro de cúpulas no cargado) si hay `savia-vaults.users.json`: antes devolvían la cúpula sintética sin autorizar. Hallazgo P2 de la revisión de Codex de la #1806.
