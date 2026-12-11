---
version_bump: patch
section: Fixed
---

### Fixed

- SE-468 AC5: el detector de vacuidad de gates de workflow analiza el valor YAML de `continue-on-error` e `if` (paso y job) en vez de una regex: comentario final, comillas, mayúsculas y `${{ }}` también enmascaran; un YAML ilegible o sin PyYAML falla cerrado (W1)
