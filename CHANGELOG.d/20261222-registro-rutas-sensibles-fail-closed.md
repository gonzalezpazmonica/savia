---
version_bump: patch
section: Fixed
---

### Fixed

- `block-sensitive-tracking.sh` falla cerrado si `config/sensitive-paths.yaml` existe pero no se puede leer o interpretar (vacío, YAML inválido, claves duplicadas, esquema incompleto, enlace roto). El parser es el mismo que usa el pre-commit (`.claude/hooks/lib/sensitive-registry.py`). Con el registro roto se bloquea todo Edit/Write dentro del proyecto hasta repararlo desde fuera de esas herramientas.
- El hook bloquea también el evento incompleto (`{}`, sin `tool_name`, `Edit`/`Write` sin `file_path`, o que no sea un único objeto JSON). El stdin vacío sigue saliendo 0.
