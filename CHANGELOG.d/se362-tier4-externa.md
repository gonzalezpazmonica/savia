---
version_bump: patch
section: Changed
---

### Changed

- SE-362, enmienda 2026-12-01 (decisión de la operadora): una PR tier 4 no núcleo podrá fusionarse sin ella con el OK de una parte tercera sobre el SHA exacto (persona distinta de la autora o Codex lanzado por `merge-sprint.sh` con plantilla fija), más APPROVE de correctness y security y CI completa. El núcleo de gobernanza (ejecutor, clasificador, política, control, reglas de autonomía y merge grant, Regla 8, permisos) lo sigue fusionando solo ella. Regla 8, `autonomous-safety*` y `savia-core.md` actualizados; la implementación la hará Codex con esta spec.
- Tras la revisión r1: el núcleo es siempre tier 4 (sube `opencode.json` y las piezas del ejecutor), incluye `derived.sh`, `derived-paths.txt` y `AGENTS.md`, los principios éticos quedan en el núcleo hasta que decida la operadora, y el deny de `~/.savia/merge-sprint/` se declara requisito de instalación. Comprobador `tests/se362_spec_check.py` con su bats.
