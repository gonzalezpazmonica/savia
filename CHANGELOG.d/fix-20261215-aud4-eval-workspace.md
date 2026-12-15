---
version_bump: patch
section: Fixed
---

### Fixed

- La matriz de cobertura de evals ya no da por cubierto un caso solo porque lleve la clave `aggregate`: lo ejecuta con el runner real y cuenta solo los que cumplen. Escribe sus salidas con reemplazo atómico, sin seguir enlaces simbólicos, rechaza un `output/` que resuelva fuera de la raíz y deja las salidas en 0644.
- `eval-workspace.sh` respeta el código de salida de la suite mock y exige un resumen válido (al menos un test pasado, ninguno fallido).
- `eval-agent.sh` rechaza nombres de agente con rutas y su plantilla ya no declara casos evaluados (`pairs_available`, `pairs_evaluated: 0`).
- `eval-lint.sh` valida el esquema completo (tipos y propiedades extra) y falla si no hay validador.
- `eval-improvement-suggest.sh` devuelve 2 ante argumentos inválidos o un `--report` inexistente.
