---
version_bump: patch
section: Fixed
---

### Fixed

- Los gates de soberanía (hook bash, plugin OpenCode y auditoría post-escritura) aplican las exenciones de hooks, fixtures y scripts del shield solo desde la raíz del repo: `docs/tests/hooks/x.md` o `docs/scripts/data-sovereignty-x.md` ya no saltan el escaneo; un directorio `labs/` o `vaults/` versionado en el repo público ya no cuenta como destino protegido (pasada sistemática de la fusión 10)
- `pre-commit-sovereignty.sh` escanea el blob del índice (no el árbol de trabajo), lista los ficheros con `-z` (los nombres no ASCII se saltaban en silencio) y decodifica todos los bloques base64 (antes solo los 20 primeros)
