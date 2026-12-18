---
version_bump: patch
section: Fixed
---

### Fixed

- KG: el export del grafo construido por defecto filtraba la memoria privada (`project_id` NULL). `knowledge-graph.py build` marca ahora cada entidad con `origin` (public/private, pegajoso a privado) y `kg-export-filter.py` solo exporta filas públicas o de proyectos autorizados; las filas sin clasificar no salen y un KG con filas sin la columna aborta.
- KG: `kg-export.sh import` guarda el KG local existente en `.bak` antes de sustituirlo por la copia filtrada.
