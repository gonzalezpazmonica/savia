---
version_bump: patch
section: Fixed
---

### Fixed

- `backlog-pbi-crud.sh`, `twin-anonymize.sh` y `loop-budget-check.sh` dejan de meter datos dentro del programa sed (clase L4): sustitución literal con awk por ENVIRON o python3 por argv. Un título de PBI con `/`, `&` o `/w` ya no rompe el campo ni escribe ficheros; títulos y valores multilínea y campos fuera de `^[a-z_][a-z0-9_]*$` se rechazan. `twin-anonymize` anonimiza literalmente nombres de proyecto con metacaracteres (`a.b` ya no borra `axb`). `loop-budget-check` falla cerrado si el tope, el total de tokens o la racha de CI no son enteros, y cierra la inyección por subíndice aritmético (`x[$(orden)]`).
