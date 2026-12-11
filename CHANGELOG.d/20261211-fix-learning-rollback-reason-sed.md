---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/learning-rollback.sh` (P1, auditoría externa): en modo `--no-git`, `--reason` ya no se interpola en un programa de `sed` (un salto de línea añadía un comando `w fichero`). El motivo se escribe con Python como dato y los motivos con salto de línea o retorno de carro se rechazan (exit 2). Tres tests nuevos (`tests/test-learning-rollback-reason-sed.bats`).
