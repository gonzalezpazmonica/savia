---
version_bump: minor
section: Added
---

### Added

- Glosario `ubiquitous-language`: estado `certified` con persona y fecha ISO (`{state: certified, person, date}`, la misma forma que el glosario SKOS de SaviaDomains). Solo lo escribe `extract-domain-entities.py --certify TERM --person NOMBRE`; la extracción nunca certifica, una fila certificada no se degrada y pasa a `[INCONSISTENT]` (conservando persona y fecha) solo si la fuente trae una definición explícita distinta en una tabla `| Term | Definition |`; la primera frase heurística no la degrada. El export conserva el estado previo de cada fila (nunca asciende `[REVIEW]` o draft ni escribe `existing`; `existing` se lee como `stable`). Las celdas con `\|` se respetan al certificar y al marcar `[INCONSISTENT]`, y solo cuenta como definición explícita la columna `Definition` de la tabla de la fuente. El informe cuenta términos por estado. Marcar `[INCONSISTENT]` conserva las columnas extra de la fila y el export deja `[REVIEW]` si la fila previa no tenía celda de estado.
