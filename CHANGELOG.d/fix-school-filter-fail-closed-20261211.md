---
version_bump: patch
section: Fixed
---

### Fixed

- `savia-school-security.sh filter-content` (auditoría Codex): el filtro de contenido ya no falla abierto. Si `grep` falta o `SCHOOL_FORBIDDEN_KEYWORDS` es una regex inválida (exit de grep distinto de 0 y 1), bloquea con motivo en stderr y exit 1 en vez de imprimir «Content approved».
