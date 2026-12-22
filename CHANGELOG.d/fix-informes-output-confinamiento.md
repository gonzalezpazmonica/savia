---
version_bump: patch
section: Fixed
---

### Fixed

- El generador de informes ya no escribe fuera de `output/` (rutas con `..`, absolutas o enlaces simbólicos) y rechaza nombres de proyecto o sprint con separadores de ruta
- El informe ejecutivo ya no inventa los proyectos Alpha y Beta: exige `--datos` con los datos reales (el ejemplo solo con `--demo true`) y rechaza `--format docx`, que no estaba implementado
