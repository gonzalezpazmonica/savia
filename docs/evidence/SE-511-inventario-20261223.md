# SE-511 — Evidencia por criterio (2026-12-23)

Inventario sobre `origin/main` 762b3888d. La spec sigue IMPLEMENTING: AC-3 no se cumple.

| AC | Estado | Evidencia |
|---|---|---|
| AC-1 | Cubierto | `tests/test-se511-context-fixed.bats` (tests `AC-1`) |
| AC-2 | Cubierto | idem, tests `AC-2` |
| AC-3 | **No cumple** | Caracteres / 4: 3.334 + 142 = 3.476. Con el proveedor: 6.273 > 5.000 (`docs/evidence/SE-511-AC3-medicion.md`, 2026-11-28). La CI (`scripts/ci-extended-checks.sh`, paso 12) juzga solo caracteres / 4, así que su PASS no significa que AC-3 esté cumplido. |
| AC-4 | Cubierto | tests `AC-4`; `.ci-baseline/context-fixed-*.count` |
| AC-5 | Cubierto | `tests/test-se511-s2-savia-core.bats`; CI, paso 12 |
| AC-6 | Cubierto | idem y `tests/test-se483-identity.bats` |
| AC-7 | Cubierto en Claude Code; parcial en OpenCode | Tests `AC-7` con los cuatro perfiles. En OpenCode, commit en `main` y push forzado tienen guard TS; la tercera llamada idéntica no tiene guard TS (`.opencode/plugins/lib/before-guards.ts`). La regla sigue como texto en `savia-core.md` (Fail-safe). |
| AC-8 | Cubierto para Claude Code | tests `AC-8`. Desde 2026-12-23 `--gates` también rechaza matcher que no cubre la herramienta, `async`, `if`, orden que enmascara el código de salida y `disableAllHooks`. `--gates` no comprueba los guards TS. |
| AC-9 | Cubierto | `docs/evidence/SE-511-D4-validacion.md`, `SE-511-D4b-validacion.md` |
| AC-10 | Cubierto | D4 dio REVERT y se revirtió; D4b dio GO (#1527) |
| AC-11 | Cubierto por comportamiento | tests `AC-11`. La spec pide comprobarlo con `confidentiality-scan.sh` y ningún test de SE-511 lo invoca. |

Desviaciones de D2 que siguen abiertas: el reloj no se fija y el medidor no llama al endpoint de conteo del proveedor (requiere credencial).
