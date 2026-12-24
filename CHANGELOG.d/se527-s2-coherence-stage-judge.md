---
version_bump: patch
section: Changed
---

### Changed

- SE-527 S2: los cuatro sub-jueces de Coherence Court pasan a un único `coherence-stage-judge` con cuatro modos (factual, scope, objectives, premise-drift). Catálogo 86 → 83. Los nombres antiguos dejan de existir: quien invoque `coherence-factual-judge`, `coherence-scope-judge`, `coherence-objectives-judge` o `coherence-premise-drift-judge` recibirá un error. Mismas herramientas, nivel L1 y tier. Validación A/B en `docs/evidence/SE-527-S2-*.md`.
- Los README y `docs/readme*` en todos los idiomas declaran ya el número real de agentes; algunos seguían diciendo 90, 65, 43 o 27.
- El comprobador de agentes retirados ve ahora los nombres escritos en una lista en prosa separada por comas.
