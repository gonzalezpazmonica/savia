---
version_bump: patch
section: Fixed
---

### Fixed

- acm-enforcement: la ruta se normaliza respecto al workspace (`./`, `..`, `//`, absolutas) antes de clasificarla; JSON malformado o `jq` ausente fallan cerrados (exit 2) en vez de dejar pasar. acm-turn-marker: el marcador solo se crea al leer un `INDEX.acm` existente y canónico dentro del workspace (auditoría Codex 2026-12-16).
