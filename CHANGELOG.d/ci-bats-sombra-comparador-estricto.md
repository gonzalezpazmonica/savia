---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/ci-bats-sombra-compare.py` ya no puede dar verde con una matriz de grupos vacía o recortada (sin grupos fijos o sin grupos de selección) ni con jobs en el run de la sombra que la matriz vigente no prevé. Se añaden tests negativos para esos tres casos, además de los de grupo ausente, cancelado, omitido y sin log o resultados.
