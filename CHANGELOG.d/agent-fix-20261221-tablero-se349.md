---
version_bump: patch
section: Fixed
---

### Fixed

- savia-runs (SE-349): la columna de revisión aprobada se presentaba como lista aunque la CI estuviera pendiente o desconocida; pasa a llamarse REVIEW APPROVED, la vista muestra por separado espera humana, CI, conflictos, vigencia de la revisión y autoridad, y el JSON añade `factors` sin cambiar estados ni campos existentes.
