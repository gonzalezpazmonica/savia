---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de los guardas de cúpulas, vault y ADB: `<>` cuenta como escritura; un enlace a una nota N3 se deniega aunque la orden lleve otra ruta; las cabeceras `for` y los enlaces con nombre parecido (`run` frente a `runs/`) ya no dan falsos avisos; el guarda de frontmatter valida el documento resultante de un `Edit` o `MultiEdit`, resuelve enlaces y bloquea si no puede evaluar; `vault-validate.py` rechaza N1 y proyecto ajeno también en `projects/<slug>/vault/`; el guarda ADB bloquea `dd` con cualquier orden de operandos, solo trata `root` como subcomando y falla cerrado sin `timeout` o sin grep con PCRE.

Segunda ronda de revisión: `adb wait-for-device root` y `adb -s "a b" root` seguían pasando con el patrón nuevo de `root`; ahora se bloquea todo `root` que aparezca tras `adb` salvo dentro de `adb shell …` (`adb shell echo root` sigue pasando). Un error de ejecución de grep (código 2) en el prefiltro o en un patrón concreto bloquea en vez de contar como «sin coincidencia». Los casos compartidos de paridad Python/TS incluyen ahora `<>`, enlace N3 con otra ruta, cabecera `for` y `run` frente a `runs/`.

Reparto del arreglo: `scripts/vault-validate.py` y el gemelo TS de dome-guard (`scripts/opencode-plugin/savia-gates/lib/dome-guard.ts`) van aplicados en esta rama. Los cambios en `.claude/hooks/` (`dome-guard.sh` vía `lib/dome_guard.py`, `vault-frontmatter-gate.sh`, `android-adb-validate.sh`) son núcleo de guardas y van como parche fuera del repo (`parches/aud3-dome-guard-adb-hooks.patch`) para que los aplique la orquestadora. Las cuatro suites nuevas (`test-dome-guard-audit3`, `test-android-adb-validate-robust`, `test-vault-frontmatter-gate-resolve`, `test-vault-validate-scope`) entran en el paso de CI «Dome guard parity» con el segundo parche (`parches/aud3-dome-guard-adb-ci.patch`), que debe aplicarse en el mismo commit que el de los hooks: antes, la CI se pone en rojo. Hasta entonces las pruebas de hooks siguen en rojo en esta rama y en verde con el parche aplicado.
