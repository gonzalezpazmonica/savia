---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/truth-tribunal.sh aggregate`: el `score:` de un YAML de juez se interpolaba en código Python (ejecución de código arbitrario). Ahora se valida como número en [0,100] y viaja como argumento; un score no numérico o fuera de rango da veredicto ITERATE con `reason: invalid_score`. Además, sin los 7 jueces el veredicto ya no puede ser PUBLISHABLE: baja a CONDITIONAL con `reason: incomplete_judges` (auditoría externa de bc04e00, hallazgos P1 1 y 2).
