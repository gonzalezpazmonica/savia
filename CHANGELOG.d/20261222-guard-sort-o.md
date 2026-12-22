---
version_bump: patch
section: Security
---
- **`tests/hooks/test-dome-guard-destinos.bats`**: el guard de cúpulas debe preguntar cuando un programa conocido escribe en un destino que no se puede leer (`sort -o "$f"`, `tee "$f"`, `sed -i … "$f"`, `curl -o "$f"`, `cp x "$f"`, `> "$f"`, argumentos que llegan por `xargs`) o con un comodín pegado a una opción corta; también cuando tras el destino van opciones con valor, dentro de `bash -c "…"` o `eval`, con `<>` y tras un `cd` ilegible. Coste conocido: con un registro de cúpulas presente, órdenes corrientes como `> "$f"`, `mkdir -p "$d"`, `tee "$f"` o `> "$TMPDIR/a"` pasan a preguntar; donde los avisos se deniegan solos, equivale a prohibirlas (frecuencia sin medir). Límite conocido: tras `--`, un nombre que parece una opción (`mkdir -- -m "$d"`) todavía pasa. El arreglo de los dos guards (bash y TypeScript) va en un parche aparte que aplica una persona; sin él estos tests fallan.
