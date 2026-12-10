---
version_bump: patch
section: Fixed
---

### Fixed

- Seguridad (SE-466): el requirements vendorizado de `external/anthropic-skills/mcp-builder` queda fijado con `==` (`anthropic==0.39.0`, `mcp==1.30.0`) y se retiran las dos excepciones `unpinned:` de la línea base OSV, que vuelve a encoger. `mcp==1.1.0` (mínimo de upstream) tiene avisos high en OSV; se eligió 1.30.0, versión limpia y compatible con `>=1.1.0`. El pin es de Savia, no de upstream.
