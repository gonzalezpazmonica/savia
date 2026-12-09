---
version_bump: patch
section: Fixed
---

### Fixed

- El guard de soberanía de OpenCode bloquea contenido de más de 50 caracteres si falta el clasificador o el decisor, en vez de omitir la clasificación (P1 de fusion8).
- El hook bash `data-sovereignty-gate.sh` ya no da por buena una respuesta ALLOW/WARN del daemon sin autenticar: el clasificador local se ejecuta siempre (parche aparte por tocar `.claude/hooks`).
