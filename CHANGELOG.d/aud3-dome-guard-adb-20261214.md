---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de los guardas de cúpulas, vault y ADB: `<>` cuenta como escritura; un enlace a una nota N3 se deniega aunque la orden lleve otra ruta; las cabeceras `for` y los enlaces con nombre parecido (`run` frente a `runs/`) ya no dan falsos avisos; el guarda de frontmatter valida el documento resultante de un `Edit` o `MultiEdit`, resuelve enlaces y bloquea si no puede evaluar; `vault-validate.py` rechaza N1 y proyecto ajeno también en `projects/<slug>/vault/`; el guarda ADB bloquea `dd` con cualquier orden de operandos, solo trata `root` como subcomando y falla cerrado sin `timeout` o sin grep con PCRE.

Reparto del arreglo: `scripts/vault-validate.py` y el gemelo TS de dome-guard (`scripts/opencode-plugin/savia-gates/lib/dome-guard.ts`) van aplicados en esta rama. Los cambios en `.claude/hooks/` (`dome-guard.sh` vía `lib/dome_guard.py`, `vault-frontmatter-gate.sh`, `android-adb-validate.sh`) son núcleo de guardas y van como `docs/patches/aud3-dome-guard-adb-hooks.patch` para que los aplique la persona (`git apply docs/patches/aud3-dome-guard-adb-hooks.patch`); hasta entonces las pruebas `test-dome-guard-audit3`, `test-vault-frontmatter-gate-resolve` y `test-android-adb-validate-robust` siguen en rojo en esta rama y en verde con el parche aplicado.
