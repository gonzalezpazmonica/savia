---
version_bump: patch
section: Fixed
---

### Fixed

- La regla `pr-head` de `workflow-hmac-check.py` mira la estructura del workflow: en `pull_request_target` deja nombrar la cabeza solo en el env de un paso (el contraste TOCTOU de `control-epoch.yml`) y bloquea cualquier checkout que no sea de la base (incluido `refs/pull/N/merge` y la indirección por env, que antes pasaban) y las órdenes git que materializan otra ref. La suite nocturna estaba en rojo por esto desde el 2026-11-23.
