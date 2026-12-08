---
version_bump: patch
section: Changed
---

### Changed

- Rediseño del lint de contención de rutas (PR 1795). El análisis de flujo de `scripts/path-contain-lint.sh` (siete rondas de revisión, cada una con una variante nueva: reasignaciones, `die` que no sale, cortes en subshells, `exit` como argumento) se sustituye por una regla sintáctica que cierra la clase por construcción: un borrado recursivo cuyo argumento lleva una expansión (`$x`, `${x}`, `$(…)`, comillas inversas) fuera de `safe_rm_rf` es hallazgo; los borrados con rutas literales siguen permitidos.
- Nueva `safe_rm_rf <raíz> <ruta>` en `scripts/lib/path-contain.sh`: comprueba la contención al ejecutarse (`realpath -m`, prefijo `raíz/`, rechazo de `..`, de enlaces que salen, de ruta vacía, de la raíz misma y de una raíz inexistente o `/`) y solo entonces borra; si no, rc 1 sin borrar nada.
- Migrados a `safe_rm_rf` los borrados de temporales que antes dependían de `require_contained` (`ci-preflight-clean.sh`, `ci-selector-propias-mutantes.sh`, `gates-basura-sweep.sh`, `pr-plan-gates.sh`, `resolve-pr-conflicts.sh`, `standards-compliance-gate.sh`) y el de `_branch_cleanup` en `savia-branch.sh`. La lista base `scripts/path-contain.baseline` no gana ninguna entrada.
- `resolve-pr-conflicts.sh` ya no lleva una copia propia de `require_contained` para la copia de tres ficheros de `auto-rebase-open-prs.yml`: el workflow copia ahora `scripts/lib/path-contain.sh` y, sin la librería, el resolvedor sale con 3 antes de crear el temporal.
- Tests: nueva suite `tests/test-path-contain-safe-rm.bats` (`safe_rm_rf` y regla del lint). Los casos de las siete rondas siguen como regresión: el rm directo sigue siendo hallazgo y el mismo escenario con `safe_rm_rf` queda limpio.
