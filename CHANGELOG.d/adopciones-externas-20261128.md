---
version_bump: patch
section: Changed
---

### Changed

- Planificación: seis ideas de tres análisis de repos externos (claude-code-templates, open-ontologies, auto-ontology) entran como propuestas, sin código ni dependencias: SE-540 (TDD gate rojo-verde), SE-541 (gate de «no cubierto» en las cúpulas), y enmiendas propuestas a SE-354 (el L1 de los subagentes con Bash se cumple en ejecución, con el choque con la congelación de autoridad declarado), SE-481 R7 (el esquema de entidades de Vaults falla cerrado) y SE-086 (estado `certified` en el lenguaje ubicuo). En SE-540, una orden de test con tubería o encadenada (`| tail`, `|| true`) no cuenta como verde ni limpia el aviso de cambios sin suite, y sin orden de test declarada no hay suite completa.
