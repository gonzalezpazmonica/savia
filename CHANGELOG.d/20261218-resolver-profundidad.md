---
version_bump: patch
section: Fixed
---

### Fixed

- El índice AUTO de `docs/RESOLVER.md` no listaba 18 skills: `resolver-md-generate.sh` exploraba 2 niveles y `skills-md-generate.sh` 4, así que las 17 skills anidadas de `professional-domain` (controlling, finance, labour, legal, sales) y `diagram-design` no eran localizables por intent. Ambos generadores usan ahora la misma profundidad (`-mindepth 2 -maxdepth 4`). El RESOLVER pasa de 139 a 157 skills; los alias manuales de OVERRIDE no cambian.
- `skills-manifest.json` estaba sin regenerar desde 2026-10-03 y le faltaban `diagram-design`, `harness-architecture`, `merge-plan` y `reverse-engineering-sovereignty` (ausencias accidentales, ninguna retirada ni oculta). Regenerado con el script; ningún ID nuevo se activa ni cambia de permisos, solo pasa a ser localizable.
- Test nuevo `tests/test-skills-index-coherencia.bats`: falla si una skill de `SKILLS.md` no aparece en el índice AUTO del RESOLVER ni en el manifiesto, salvo las de `tests/fixtures/skills-index-exclusions.txt` (nombre | motivo; hoy vacía).
