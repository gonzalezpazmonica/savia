---
version_bump: patch
section: Fixed
---

### Fixed

- `savia-bridge.py` (auditoría externa de Codex, P2): `GET /connectors` devolvía `connectors.json` sin credenciales. Ahora llama a `_require_auth()`, igual que el resto de rutas no públicas: sin credenciales o con un bearer inválido responde 401 sin contenido.
