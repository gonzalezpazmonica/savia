---
version_bump: patch
section: Fixed
---

### Fixed

- **`scripts/learning-autonomy-criterio.py`** (SE-497 S7, D4, revisión r2): un veredicto mal formado (sin `sha`, `ts`, `verdict`, `maker` o `reviewer` legibles, o con fecha futura) deja la fuente `verdicts` en `unreadable` en vez de descartarse en silencio, porque quitar un HOLD de `n` y de `k` bajaba la tasa de HOLD. La autorrevisión solo descarta APPROVE; un HOLD de la propia autora sigue contando. Un incidente solo es no-P0 si declara exactamente `P1`, `P2` o `P3`; sin severidad o con otra cuenta como P0.
