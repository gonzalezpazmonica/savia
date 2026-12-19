---
version_bump: patch
section: Fixed
---

### Fixed

- dispatch-table.py admite el guion en los matchers (`mcp__savia-vaults__.*`): el matcher nuevo de settings.json hacía abortar `generate` y desincronizaba la tabla del despachador. La tabla `hooks/routing-pretooluse.tsv` se regeneró con `write`
