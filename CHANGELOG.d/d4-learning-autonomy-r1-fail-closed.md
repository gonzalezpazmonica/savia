---
version_bump: patch
section: Fixed
---

### Fixed

- **`scripts/learning-autonomy-criterio.py`** (SE-497 S7, D4, revisión r1): fail-closed dentro de cada fuente. Un HOLD sin severidad o con severidad distinta de `P2`/`P3` cuenta como P0/P1; un veredicto sin `maker` no es independiente y `maker`/`reviewer` se comparan sin espacios ni mayúsculas; un incidente sin fecha legible o con fecha futura deja la fuente `incidents` ilegible. Con `--evidence`, `learning-autonomy.sh` publica el `--p-consistent` de la CLI como `p_consistent_cli_ignored`.
