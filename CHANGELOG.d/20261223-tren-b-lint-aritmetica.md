---
version_bump: patch
section: Security
---

### Fixed

- `sovereignty-pack.sh` rechaza un `--tier` que no sea 1, 2 o 3. Antes, un valor preparado llegaba a una comparación aritmética y podía ejecutar órdenes.
- El control de datos sin validar en aritmética vuelve a pasar: se retiran cinco excepciones que ya no correspondían a ninguna línea y se reescriben dos comprobaciones que daba por inseguras sin serlo.
