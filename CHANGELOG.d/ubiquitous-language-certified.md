---
version_bump: minor
section: Added
---

### Added

- Glosario `ubiquitous-language`: estado `certified` con persona y fecha ISO (`{state: certified, person, date}`, la misma forma que el glosario SKOS de SaviaDomains). Solo lo escribe `extract-domain-entities.py --certify TERM --person NOMBRE`; la extracción nunca certifica, una fila certificada no se degrada y pasa a `[INCONSISTENT]` (conservando persona y fecha) solo si la fuente trae una definición explícita distinta en una tabla `| Term | Definition |`; la primera frase heurística no la degrada. El export conserva `stable` e `[INCONSISTENT]` y `existing` cuenta como `stable`. El informe cuenta términos por estado.
