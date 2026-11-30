# Auditoría de mutación — PR #1716 (lint execSync con cadena, L3 TS/JS)

Fecha: 2026-11-30. Objeto: `scripts/lint-execsync-cadena.sh` de `e964388be`.
Suite base: `tests/test-lint-execsync-cadena.bats` (16 tests, verde).
Suite nueva: `tests/test-lint-execsync-mutantes.bats` (27 tests, verde).

Es un detector: un mutante vivo significa que el lint deja pasar un
`execSync(`…${x}…`)` nuevo y sale 0 (lección L8). Un test que pasa también con el
mutante no protege nada (L15).

Método: 49 mutantes dirigidos. Cada uno es una sustitución de texto única, con
comprobación de que el patrón aparece una sola vez. Se aplica a una copia del lint
ya arreglado bajo `~/.cache/quema-tmp/`. Cada copia corre las dos suites con bats.
La suite nueva lee `LINT_UNDER_TEST`, que apunta a la copia. La suite base no lo
lee (`LINT` es fijo), así que el arnés la ejecuta desde una copia derivada fuera
del repo con dos sustituciones de texto: `REPO_ROOT` fijo al worktree y
`LINT="${LINT_UNDER_TEST:-…}"`. Los tests de la base no cambian. La columna
«suite base» indica si la suite de #1716 sola lo mataba. Los mutantes M18, M20 y M25-M30 tocan el código
añadido por los arreglos de esta auditoría.

## Defectos encontrados (los cuatro daban 0 hallazgos)

| Id | Qué dejaba pasar | Ejemplo |
|---|---|---|
| D1 | alias de child_process | `import { execSync as sh } from "node:child_process"; sh(\`tar ${f}\`)`, `import * as proc …; proc.exec(cmd)`, `const { exec: run } = require(…)`, `await import(…)`, `const run = promisify(exec)` |
| D2 | ficheros `.mts` y `.cts` | `projects/x/src/a.mts` con `execSync(cmd)` no se analizaba |
| D3 | `execFile`/`execFileSync` con `shell: true` | `execFileSync(\`ls ${dir}\`, [], { shell: true })` |
| D4 | regex con comilla o acento grave | `const re = /\`/g;` abría una plantilla falsa y ocultaba el resto del fichero |

D4 es exactamente la clase L8: el lexer se desincroniza y el detector dice «0» sin
haber mirado. Ahora el lexer reconoce los literales de regex por contexto (tras
`(,=:[!&|?{};+-*%<>~^`, al principio o tras `return`/`typeof`/…) y deja su cuerpo
en blanco. Una `/` que no cierra en su línea no se toma por regex. Límite
conocido: no reconoce las regex dentro de `${…}` de una plantilla.

Arreglo con TDD: tests en rojo en `acdfa8843` (D1-D3: 14/20) y `025b5dd80` (D4: 0/2);
arreglos en `21f4bdc26` y `141538b8c`.

## Resultado

| Mutante | Qué rompe | Suite base | Base + nueva |
|---|---|---|---|
| M01 | sin execSync | muere | muere |
| M02 | sin exec | muere | muere |
| M03 | sin execAsync | sobrevive | muere |
| M04 | sin spawn | muere | muere |
| M05 | sin spawnSync | muere | muere |
| M06 | shell solo `true` (no `shell: "/bin/bash"`) | sobrevive | muere |
| M07 | spawn nunca con shell | muere | muere |
| M08a | receptor `child_process` fuera | sobrevive | muere |
| M08b | receptor `childProcess` fuera | sobrevive | muere |
| M08c | receptor `cp` fuera | sobrevive | muere |
| M09a | sin .js | muere | muere |
| M09b | sin .mjs | muere | muere |
| M09c | sin .cjs | sobrevive | muere |
| M09d | sin .jsx | sobrevive | muere |
| M09e | sin .tsx | sobrevive | muere |
| M09f | sin .mts (D2) | sobrevive | muere |
| M09g | sin .cts (D2) | sobrevive | muere |
| M10a | salta nombres con espacio o no ASCII | sobrevive | muere |
| M10b | `git ls-files` sin `-z` (nombres citados) | sobrevive | muere |
| M11a | lista base como prefijo | sobrevive | muere |
| M11b | la entrada de la lista base no se consume | sobrevive | muere |
| M11c | la lista base ignora el fichero | sobrevive | muere |
| M12a | sale 0 con hallazgos nuevos | muere | muere |
| M12b | sale 0 si además hay entradas obsoletas | sobrevive | muere |
| M13a | no informa del número de ficheros | muere | muere |
| M13b | modo git cuenta ficheros fuera de alcance | muere | muere |
| M14 | lista base ilegible no falla | sobrevive | muere |
| M15 | fichero ilegible no falla | muere | muere |
| M16 | execSync/spawnSync con receptor ajeno no cuentan | sobrevive | muere |
| M17 | sin filtro de `function exec(` | sobrevive | muere |
| M18a | sin alias `import * as` / `require` (D1) | sobrevive | muere |
| M18b | sin alias con nombre (D1) | sobrevive | muere |
| M18c | sin `promisify` (D1) | sobrevive | muere |
| M18d | sin prefijo `node:` (D1) | sobrevive | muere |
| M18e | alias de cualquier módulo (D1) | sobrevive | muere |
| M18f | alias con receptor también cuenta (D1) | sobrevive | muere |
| M19a | git sin `--others` (nuevos no versionados) | sobrevive | muere |
| M19b | git sin `--cached` (versionados) | muere | muere |
| M20 | sin execFile/execFileSync con shell (D3) | sobrevive | muere |
| M21 | plantilla con `${` como literal | muere | muere |
| M22 | concatenación: `any` en vez de `all` | muere | muere |
| M23 | sin enmascarar cadenas | muere | muere |
| M24 | sin quitar comentarios | muere | muere |
| M25 | sin reconocer regex (D4 revertido) | sobrevive | muere |
| M26 | toda `/` abre regex (división incluida) | sobrevive | muere |
| M27 | regex sin clases `[..]` | sobrevive | muere |
| M28 | regex sin escapes | sobrevive | muere |
| M29 | regex tras `return` no reconocida | sobrevive | muere |
| M30 | regex sin cerrar en la línea se toma por regex | sobrevive | muere |
| M31 | `++`/`--` postfijo abre regex (D4b revertido) | — | muere |
| M31b | solo `++` reconocido, `--` abre regex | — | muere |
| M31c | solo `--` reconocido, `++` abre regex | — | muere |
| M31d | todo `+`/`-` anula la regex (también el binario) | — | muere |
| M32 | `</` de JSX abre regex (D4b revertido) | — | muere |
| M32b | todo `<` anula la regex (también `n < /x/`) | — | muere |

Puntuación: suite base 17/49 (34,7 %); base + nueva 49/49 (100 %) en la primera
ronda. «100 %» vale para los mutantes elegidos, no para todo el lexer: la
revisión de la ronda 1 encontró que el contexto de regex de D4 daba falsos
negativos con `c++ / 2; execSync(…); 1 / 3` o `</td>…{execSync(…)}…</td>` en
una sola línea (D4b), y ningún mutante lo cubría. Ronda 2: D4b arreglado y
seis mutantes más (M31-M32b, «—» en suite base: el código no existe en #1716),
todos muertos por la suite nueva. Los 49 de la primera ronda se repitieron contra
el lint con D4b: 48 seguían muertos y M30 revivió, porque `c++ / 2` (el
fichero `s.ts` que lo mataba) ya no abre regex. Lo mata ahora el test «M30»
(`<span>/` sin cierre en su línea, `execSync` en la siguiente). Total: 55/55.
No hay mutantes equivalentes.

## TDD (rojo contra el código o el mutante)

Contra el lint de #1716 (antes de D1-D3):

```
not ok 6 D1: import { execSync as sh } de child_process y sh(plantilla) sale 1
not ok 7 D1: import * as proc / import proc de child_process y proc.exec(cmd) sale 1
not ok 8 D1: require y await import con alias desestructurado salen 1
not ok 9 D1: promisify(exec) con otro nombre sale 1
not ok 11 D3: execFile y execFileSync con shell: true y orden no literal salen 1; sin shell 0
not ok 12 M09/D2: se analizan .ts .tsx .js .jsx .mjs .cjs .mts y .cts
```

Contra el lint antes de D4 (`025b5dd80`):

```
not ok 1 D4: regex con acento grave o comilla no oculta las llamadas siguientes
not ok 2 D4: la división no se toma por regex y exec( dentro de una regex no cuenta
```

Contra el mutante M30 (ronda 1, antes de D4b):

```
not ok 1 D4: regex con acento grave o comilla no oculta las llamadas siguientes
#   `[[ "$output" == *".opencode/plugins/s.ts:2:"* ]]' failed
```

Contra el mutante M30 (ronda 2, sobre el lint con D4b):

```
not ok 27 M30: una / en contexto de regex sin cierre en su línea no se cierra en la siguiente
```

Contra el mutante M32b:

```
not ok 26 D4b/M32b: un < con espacio antes de la regex sigue abriendo regex
```

Contra el lint antes de D4b (`a92c0c7a6`):

```
not ok 23 D4b/M31-M32: ++, -- y </ de JSX no abren regex aunque haya otra / en la línea
```

Los demás supervivientes de la suite base mueren con el test que lleva su id en
el nombre (M03, M06, M08, M09, M10, M11, M12, M14, M16, M17, M19).

## Árbol real

`bash scripts/lint-execsync-cadena.sh --root <worktree de origin/main>`:
`ficheros analizados: 279 · órdenes de shell con cadena: 0 (en lista base: 0, nuevos: 0)`.
Con los arreglos el resultado es el mismo: los alias, las regex y `execFile` con
shell no aparecen en main. La lista base no se ha tocado.

## Fuera de alcance (anotado)

- `cp["exec"](cmd)` (acceso con corchetes) y alias reasignados (`const run = cp.exec`).
- Regex dentro de `${…}` de una plantilla.
