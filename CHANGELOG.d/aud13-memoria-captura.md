---
version_bump: patch
section: Fixed
---

### Fixed

- Hooks de captura de memoria (`memory-auto-capture`, `stop-memory-extract`, `memory-feedback-task`, `learning-capture-hook`): filtro de confidencialidad fail-closed (`lib/memory-confidentiality.sh`, reutiliza `guard_blocks.py`, `injection-scan.py` y `path-redact.sh`) antes de persistir; `memory-auto-capture` ya no lee ficheros fuera de la raíz del proyecto (ni vía symlink); `save_memory_file` rechaza symlinks y escribe de forma atómica; aserciones vacías de `tests/test-stop-memory-extract.bats` sustituidas por comprobaciones reales (auditoría Codex 2026-12-16)
- Filtro de confidencialidad de memoria más preciso (revisión r1): ya no descarta como secreto `mkdir -p "$DIR"`, rutas del repo, separadores markdown, nombres de variable largos ni SHA de git (el patrón de «token largo» solo salta con mayúsculas, minúsculas y dígitos; `-p` suelto deja de contar, las opciones `--password`/`--token` siguen bloqueadas). Cada rechazo deja una línea con el motivo y la longitud (nunca el texto) en `~/.savia/memory-filter-rejects.log`. `save_memory_file` exige que el directorio sea de la usuaria y no escribible por otros.
