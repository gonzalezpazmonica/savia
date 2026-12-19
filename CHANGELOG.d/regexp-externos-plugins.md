---
version_bump: patch
section: Fixed
---

### Fixed

- sycophancy-guard (OpenCode): un patrón inválido en `scripts/anti-adulation/regex-patterns.json` ya no tumba el plugin savia-foundation al importar; los patrones con cuantificadores anidados o de más de 512 caracteres se rechazan y el guard falla cerrado (L12).
- savia-gates shell-bridge: un matcher de `.claude/settings.json` inválido, desmesurado o con cuantificadores anidados bloquea con `INVALID_MATCHER` en vez de saltarse el hook, como `dual-cli/hooks.py`; los matchers de comodines (`Tool(glob)`, `Tool cmd*`, `mcp__.*`, `*.cs`) se comprueban en tiempo lineal (antes 52 s con una orden de 100 caracteres) y el resto de expresiones admite un solo cuantificador ilimitado y candidatos de hasta 4096 caracteres, con fallo cerrado (L12).
