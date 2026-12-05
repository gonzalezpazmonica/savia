---
version_bump: patch
section: Fixed
---

### Fixed

- **`scripts/mutation-audit.sh`**: el árbol aislado es ahora un repo git propio (`git init --template=` y un commit con el contenido copiado, sin hooks ni firma, sin variables `GIT_*` que apunten al repo real). Las suites que llaman a git o a los consumidores del objetivo ya pasan la línea base sin filtrar tests: la auditoría de `scripts/lib/uint.sh` con `tests/test-uint-lib.bats` completa sin `-f` (lección L15). Si git existe y el repo no se puede crear, aborta con código 3. Test nuevo: `tests/test-mutation-audit-git.bats`.
