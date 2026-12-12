---
version_bump: patch
section: Fixed
---

### Fixed

- `grounding-verify.sh` (auditoría verificación de hechos, revisión r2): un `groundings[]` con un elemento sin `id`, con `id` nulo o vacío, o que no es objeto, o un `groundings` que no es array, se ignoraba en silencio y el veredicto pasaba si las demás referencias existían. Ahora da REJECT_UNGROUNDED (exit 2).
