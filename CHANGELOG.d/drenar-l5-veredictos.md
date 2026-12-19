---
version_bump: patch
section: Fixed
---

### Fixed

- Los veredictos en JSON de `ternary-verdict`, `verification-middleware`, `sovereignty-classify` y `tribunal-tiered-runner` se codifican con `jq --arg`/`--argjson` (clase L5): un modelo, un nombre de fichero, un criterio o un juez con comillas ya no rompe el JSON ni cambia `label`, `verdict` o `security_veto`. De paso, `deterministic_matches` lista cada detección por separado, un criterio con comillas deja de contar como cubierto en la traza y `verification-middleware` exige jq.
