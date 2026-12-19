---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-aritmetica-sin-uint.sh`: lint de todo el repo (scripts/, .claude/hooks/, projects/*/scripts) para la lección L1, regla 2: ninguna variable que venga de un argumento (`$1…$9`, `${N:-…}`), del entorno (`${VAR:-…}`) o de la salida de una orden (`$(cat|jq|grep|awk|sed|head|tail …)`) entra en `$(( ))`, `(( ))`, `let` o `[[ … -gt … ]]` sin pasar antes, en la misma función, por `require_uint`, `_require_uint`, `[[ $v =~ ^[0-9]+$ ]]` (regex anclada `^…$` y de solo dígitos; `$VAR` solo si todas sus asignaciones en el fichero lo son) o `case $v in *[!0-9]*`. Análisis aproximado por función, de alcance accidental (no adversario, L11), con sus límites en la cabecera. Informa de ficheros y funciones analizados (L8) y falla cerrado (salida 2). Lista base congelada en `scripts/lint-aritmetica-sin-uint.baseline` (469 entradas, 34 de hooks) con clave fichero + variable + texto normalizado; una entrada que ya no casa solo avisa. Tests en `tests/test-lint-aritmetica-sin-uint.bats`.
