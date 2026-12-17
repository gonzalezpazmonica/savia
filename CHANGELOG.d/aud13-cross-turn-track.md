---
version_bump: patch
section: Fixed
---

### Fixed

- `cross-turn-correlation/track.py` (auditoría Codex 2026-12-16): el log ya no guarda texto del turno (solo `text_sha256` truncado); un registro corrupto o sin `domain` falla cerrado (`convergence_alert: true`, `alert_type: corrupt_state`, aviso por stderr, `--check` sale con 1); el clasificador normaliza con NFKC antes de buscar palabras clave. El umbral fijo de tres turnos queda como decisión de diseño de la operadora (`track.py:49-52`, `track.py:110-118`).
