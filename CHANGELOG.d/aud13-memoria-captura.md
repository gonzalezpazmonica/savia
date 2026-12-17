---
version_bump: patch
section: Fixed
---

### Fixed

- Hooks de captura de memoria (`memory-auto-capture`, `stop-memory-extract`, `memory-feedback-task`, `learning-capture-hook`): filtro de confidencialidad fail-closed (`lib/memory-confidentiality.sh`, reutiliza `guard_blocks.py`, `injection-scan.py` y `path-redact.sh`) antes de persistir; `memory-auto-capture` ya no lee ficheros fuera de la raíz del proyecto (ni vía symlink); `save_memory_file` rechaza symlinks y escribe de forma atómica; aserciones vacías de `tests/test-stop-memory-extract.bats` sustituidas por comprobaciones reales (auditoría Codex 2026-12-16)
