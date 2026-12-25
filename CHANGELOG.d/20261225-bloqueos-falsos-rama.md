---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lib/git_op_targets.py`: `git merge-tree`, `git merge-file` y `git patch-id` son subcomandos integrados que no mueven HEAD ni crean commits; ya no se toman por un cambio de rama ni por un commit. Tests en `tests/test-bloqueos-falsos-rama.bats`.
