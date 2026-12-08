---
version_bump: patch
section: Fixed
---

### Fixed

- El recorte del contexto fijo (SE-511) había quitado norma de la enmienda SE-362: «APPROVE correctness y security» en tier 4, «PR mixta = núcleo» y la frase de tier 4 y núcleo de la Regla 8 de `CLAUDE.md`. Se restituyen (`autonomous-safety.md`, `savia-core.md` regenerado, `CLAUDE.md`) y se recorta prosa decorativa de `CLAUDE.md` para seguir bajo la línea base (3314 ≤ 3334). Tests nuevos en `tests/bats/se362-tier4-spec-coherence.bats`.
