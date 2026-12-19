---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lint-execsync-cadena.sh` (auditoría de mutación de #1716): ahora ve tres formas que dejaba pasar con 0 hallazgos. Los alias de child_process del propio fichero (`import * as proc`, `import { execSync as sh }`, `const { exec: run } = require(..)`, `await import("node:child_process")` y `const r = promisify(exec)`), los ficheros `.mts` y `.cts`, y `execFile(`/`execFileSync(` con `shell: true`. Sobre el árbol de main sigue dando 0 nuevos. Tests de los mutantes en `tests/test-lint-execsync-mutantes.bats`; informe en `docs/evidence/mutacion/pr1716-lint-execsync.md`.
- `scripts/lint-execsync-cadena.sh`: reconoce los literales de regex (`/`/g`, `/['"]/`) y deja su cuerpo en blanco. Antes, una comilla o un acento grave dentro de una regex abría una cadena falsa y ocultaba las llamadas que venían detrás (lección L8).
- `scripts/lint-execsync-cadena.sh`: una `/` tras `++`/`--` postfijo (`c++ / 2`) o pegada a `<` (cierre JSX `</td>`) ya no abre una regex falsa. Con otra `/` en la misma línea, esa regex falsa dejaba en blanco una llamada `execSync(`…${x}…`)` y el lint daba 0.
- `scripts/lint-execsync-cadena.sh`: una `/` tras el `>` que cierra una etiqueta JSX (`<td>/{execSync(`du ${d}`)}</td>`) ya no abre una regex falsa que se cerraba en el `</td>` y ocultaba la llamada. Tras `=>` o un `>` de comparación sin etiqueta en la línea (`n > /re/`) la regex sigue reconocida. Límite: si la etiqueta abre en otra línea, o en `a<b && n>/re/` sin espacios, la `/` se toma por división.
