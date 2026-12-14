---
version_bump: patch
section: Fixed
---

### Fixed

- Los linters de seguridad ya no se dejan engañar por llamadas opcionales (`execSync?.(...)`, `RegExp?.(...)`), y el de rutas fijas en /tmp falla con error en lugar de saltarse los enlaces simbólicos dentro de su alcance (auditoría externa de Codex). Tras la revisión: el aviso de enlaces también salta en modo git cuando el enlace es un ancestro del alcance (`projects/<p>`, `projects`, `.claude`, `scripts`), y `globalThis?.RegExp(x)` se detecta.
