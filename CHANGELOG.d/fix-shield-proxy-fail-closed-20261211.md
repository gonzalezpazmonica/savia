---
version_bump: patch
section: Fixed
---

### Fixed

- Proxy Shield: un cuerpo de petición que no es JSON (objeto) ya no se reenvía intacto; el proxy responde 400 y no envía nada al proveedor. Además enmascara `tools` y `metadata` con el mismo detector que `system` y `messages` (auditoría Codex sobre bc04e00).
