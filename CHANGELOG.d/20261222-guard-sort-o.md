---
version_bump: patch
section: Security
---
- **`tests/hooks/test-dome-guard-destinos.bats`**: el guard de cúpulas debe preguntar cuando un programa conocido escribe en un destino que no se puede leer (`sort -o "$f"`, `tee "$f"`, `sed -i … "$f"`, `curl -o "$f"`, `cp x "$f"`, `> "$f"`, argumentos que llegan por `xargs`) o con un comodín pegado a una opción corta. El arreglo de los dos guards (bash y TypeScript) va en un parche aparte que aplica una persona; sin él estos tests fallan.
