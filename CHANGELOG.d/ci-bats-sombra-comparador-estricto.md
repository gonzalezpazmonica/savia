---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/ci-bats-sombra-compare.py` ya no puede dar verde con una matriz de grupos vacía o recortada (sin grupos fijos o sin grupos de selección) ni con jobs en el run de la sombra que la matriz vigente no prevé. Se añaden tests negativos para esos tres casos, además de los de grupo ausente, cancelado, omitido y sin log o resultados.
- Ronda 1 de revisión: el comparador exige además que toda etapa de `bats-tests` en ci.yml esté prevista en algún job de la sombra (salvo la ejecución de suites, que hacen los grupos bN, y las subidas de artefactos); así una PR que quite `post` o `fijos-b` de la matriz ya no da equivalencia aunque su run sea coherente con ella. Un job ausente se lista como incidencia (ya no sale «Sin incidencias») y sin `--fixture` se exige el SHA completo de 40 caracteres.
