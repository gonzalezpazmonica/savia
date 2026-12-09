---
version_bump: patch
section: Changed
---

### Changed

- SE-362, enmienda 2026-12-01 (decisión de la operadora): una PR tier 4 no núcleo podrá fusionarse sin ella con el OK de una parte tercera sobre el SHA exacto (persona distinta de la autora o Codex lanzado por `merge-sprint.sh` con plantilla fija), más APPROVE de correctness y security y CI completa. El núcleo de gobernanza (ejecutor, clasificador, política, control, reglas de autonomía y merge grant, Regla 8, permisos) lo sigue fusionando solo ella. La norma queda en `autonomous-safety.md` (sección «Merge de tier 4», fuera de la región copiada al núcleo) y en las reglas de merge-grant y merge-sprint, que se cargan bajo demanda; la implementación la hará Codex con esta spec.
- Tras la revisión r1: el núcleo es siempre tier 4 (sube `opencode.json` y las piezas del ejecutor), incluye `derived.sh`, `derived-paths.txt` y `AGENTS.md`, los principios éticos quedan en el núcleo hasta que decida la operadora, y el deny de `~/.savia/merge-sprint/` se declara requisito de instalación. Comprobador `tests/se362_spec_check.py` con su bats.
- Ronda fix1787-nucleo («núcleo intacto», decisión de la operadora 2026-12-08): `savia-core.md`, `CLAUDE.md` y las regiones `savia-core:*` de `autonomous-safety.md` vuelven al texto de main; `savia-core.md` coincide byte a byte con `tests/evals/se511-d4/variants/B2.md` (AC-6 de `test-se511-s2-savia-core.bats`, antes `not ok 17`), y el contexto fijo es 3334, sin tocar la línea base. El FAIL real de «BATS Hook Tests» fue el test 1 «real: coherente» de `se362-tier4-spec-coherence.bats` en 293d08861 (el comprobador fallaba sobre la spec real), arreglado por e8a19349d con N18; AC-6 de savia-core (la sección divergía de B2.md) fue un hallazgo local de las revisiones ci3-r1/r2, arreglado por esta restitución. Los tests de coherencia de tier 4 comprueban ahora `autonomous-safety.md` y que el núcleo no contiene la norma.
