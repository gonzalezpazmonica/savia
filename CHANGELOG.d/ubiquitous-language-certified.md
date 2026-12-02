---
version_bump: minor
section: Added
---

### Added

- Glosario `ubiquitous-language`: estado `certified` con persona y fecha ISO (`{state: certified, person, date}`, la misma forma que el glosario SKOS de SaviaDomains). Solo lo escribe `extract-domain-entities.py --certify TERM --person NOMBRE`; la extracción nunca certifica, una fila certificada no se degrada y pasa a `[INCONSISTENT]` si la definición difiere. El informe cuenta términos por estado.
