---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de los guardas de cúpulas, vault y ADB: `<>` cuenta como escritura; un enlace a una nota N3 se deniega aunque la orden lleve otra ruta; las cabeceras `for` y los enlaces con nombre parecido (`run` frente a `runs/`) ya no dan falsos avisos; el guarda de frontmatter valida el documento resultante de un `Edit` o `MultiEdit`, resuelve enlaces y bloquea si no puede evaluar; `vault-validate.py` rechaza N1 y proyecto ajeno también en `projects/<slug>/vault/`; el guarda ADB bloquea `dd` con cualquier orden de operandos, solo trata `root` como subcomando y falla cerrado sin `timeout` o sin grep con PCRE.
