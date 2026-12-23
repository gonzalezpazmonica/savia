---
version_bump: patch
section: Fixed
---

### Fixed

- Gate de evals (SE-468 S1): `gaps[]` sigue el orden fijo de la spec (`not_executed` antes que `no_baseline`) y un baseline ilegible ya no oculta que el artefacto no se ejecutó.
- Se retira la nota que daba por cubierto «Evals CI Gate» por el detector de vacuidad: ese cambio no llegó a fusionarse y el gate consta como cobertura no verificada.
