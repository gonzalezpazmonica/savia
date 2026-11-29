---
version_bump: patch
section: Changed
---

### Changed

- Planificación: SE-542 (PROPOSED) cierra la exfiltración por Bash del mapa de amenazas con cuatro capas (sandbox de red para los trabajadores, guard de salida en Bash y OpenCode, canales laterales en ramas, commits y PR, y paridad con un solo corpus) y las 10 pruebas reproducidas como regresión. Solo spec, sin código.
- SE-542 tras revisión: hook `pre-push` y ruleset de nombres de rama para los push lanzados desde un guion, con el título de PR desde guion como residuo declarado; URL de `origin` canonizada para remotos renombrados; AC propio para `allow-once` (firma, uso único, caducidad, host exacto); grant de merge por PR; qué hace el guard en cada ausencia de la lista; normalización de envoltorios como trabajo nuevo. Comprobador `tests/se542_spec_check.py` con un caso por hallazgo.
