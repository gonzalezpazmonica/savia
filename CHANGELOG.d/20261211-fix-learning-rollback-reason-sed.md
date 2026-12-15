---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/learning-rollback.sh` (P1, auditoría externa): en modo `--no-git`, `--reason` ya no se interpola en un programa de `sed` (un salto de línea añadía un comando `w fichero`). El motivo se escribe con Python como dato y los motivos con salto de línea o retorno de carro se rechazan (exit 2). Tres tests nuevos (`tests/test-learning-rollback-reason-sed.bats`).
- Revisión r1: la escritura en `--no-git` es atómica (temporal + `os.replace`) y conserva los bytes no UTF-8 del motivo, así que un fallo ya no deja la propuesta a 0 bytes; se conservan los prefijos del `sed` original: la sustitución aplica solo a `lifecycle: ` y `provenance: ` (con espacio), y el tombstone se añade tras cualquier línea que empiece por `lifecycle:` (también `lifecycle:valor` sin espacio, que no se reescribe pero sí recibe tombstone). Fuera de alcance, pendiente: el JSON del ledger sigue interpolando `$ID` y `$REASON` sin escapar las comillas.
