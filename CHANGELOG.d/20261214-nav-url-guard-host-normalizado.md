---
version_bump: patch
section: Fixed
---

### Fixed

- `nav_url_guard.py` (auditoría de Codex sobre la integración, P2): una URL como `https://%31%32%37.0.0.1/` pasaba el filtro cuando el DNS no resolvía, porque el navegador decodifica el host y llega a loopback. Ahora el host se rechaza si lleva codificación porcentual o caracteres que no sean un nombre ASCII simple (los de ancho completo se normalizan antes de comprobar).
