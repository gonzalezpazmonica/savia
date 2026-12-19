# Auditoría de mutación — PR #1647 (SE-510 S2: guards de commit, paridad bash/TS y registro de bloqueos)

Fecha: 2026-12-01. SHA auditado: `1e22d1fc48190501627a82d09be186cf64ed430e` (merge de #1647 en
`origin/main`; los cinco ficheros bajo prueba no han cambiado desde entonces).
Código bajo prueba: `scripts/guard_blocks.py`, `scripts/guard-blocks.sh`,
`.opencode/plugins/lib/guard-blocks.ts`, `.opencode/plugins/lib/before-guards.ts` y
`config/guard-ts-parity.json`. Fuera de alcance: `validate-bash-global.sh/.ts` (#1698, #1706) y
`savia-foundation.ts` (#1699).

Suites de la PR (línea base, verde):
- `.opencode/plugins/__tests__/guard-blocks.test.ts` y `se510-guard-blocks.test.ts` (bun, 15 tests).
- `tests/test-se510-s2-guard-fixes.bats` (28 tests; los 18 de AC-4 cubren el registro).

Suites nuevas (verde sobre la rama):
- `tests/test-se510-bloqueos-mutantes.bats` (11 tests, lado Python y bash).
- `.opencode/plugins/__tests__/guard-blocks-mutantes.test.ts` (3 tests, lado TS).

## Método

25 mutantes dirigidos a las líneas que añadió la PR, cada uno una sustitución de texto aplicada a
una copia del árbol bajo `~/.cache/quema-tmp/` (nunca al worktree). Por cada mutante:
- Python y bash (P, S): bun de la PR + los 18 tests AC-4 del bats de la PR (sin `setup_file`, que
  solo corre el corpus de paridad y no toca el registrador).
- TS, lista de guards y paridad (T, B, C): bun de la PR + el bats completo, corpus de paridad
  incluido (`guard-corpus-cli.ts` usa `guardNameOf` y `BEFORE_GUARDS`).

Nota de entorno: el test 5 del bats de la PR falla si `/tmp` (tmpfs) se queda sin inodos
(`git worktree add` sale 128 y el corpus da INVALID en vez de exit 4). Con `TMPDIR` en disco pasa.
Es del entorno, no del código; todas las ejecuciones de esta auditoría usan `TMPDIR` en disco.

## Resultado

| Mutante | Fichero | Qué rompe | Suite de la PR | PR + nuevas |
|---|---|---|---|---|
| P01 | guard_blocks.py | clave con permisos de grupo (0640) aceptada (`& 0o077` → `& 0o007`) | **sobrevive** | muere |
| P02 | guard_blocks.py | clave: se siguen enlaces simbólicos (sin `O_NOFOLLOW`) | muere | muere |
| P03 | guard_blocks.py | clave de menos de 32 caracteres aceptada (límite) | **sobrevive** | muere |
| P04 | guard_blocks.py | la redacción se come el prefijo (`PASSWORD=`, `--password `) | **sobrevive** | muere |
| P05 | guard_blocks.py | token largo de 32 caracteres sin tapar (`{32,}` → `{33,}`) | **sobrevive** | muere |
| P06 | guard_blocks.py | comilla sin cerrar no tapa hasta el final | muere | muere |
| P07 | guard_blocks.py | no se extrae `tool_input.command` del JSON (se firma el JSON entero) | **sobrevive** | muere |
| P08 | guard_blocks.py | opt-in `SAVIA_GUARD_LOG_INPUT` invertido | muere | muere |
| P09 | guard_blocks.py | motivo sin redactar | muere | muere |
| P10 | guard_blocks.py | un log previo 0644 no se cierra a 0600 | muere | muere |
| P11 | guard_blocks.py | log ajeno o no regular aceptado (`/dev/null`): fallo abierto | **sobrevive** | muere |
| P12 | guard_blocks.py | `--since` invertido (`>=` → `<`) | **sobrevive** | muere |
| P13 | guard_blocks.py | la tasa FP cuenta las TP | **sobrevive** | muere |
| P14 | guard_blocks.py | ancla final del id quitada (`{12}$` → `{12}`) | **sobrevive** | muere |
| S01 | guard-blocks.sh | registra también exit 1 | muere | muere |
| S02 | guard-blocks.sh | `exit "$rc"` → `exit 0` | muere | muere |
| S03 | guard-blocks.sh | copia de stdin fallida → sale 0 (fallo abierto) | muere | muere |
| S04 | guard-blocks.sh | el motivo es la primera línea aunque esté en blanco | **sobrevive** | muere |
| S05 | guard-blocks.sh | `mktemp` fallido → sale 0 (fallo abierto) | **sobrevive** | muere |
| T01 | guard-blocks.ts | nombre de guard sin `/` ni `.` | muere | muere |
| T02 | guard-blocks.ts | marca BLOCKED sin ancla de inicio | muere | muere |
| T03 | guard-blocks.ts | éxito aunque Python falle (`status === 0` quitado) | muere | muere |
| T04 | guard-blocks.ts | se firma la orden vacía en vez de la bloqueada | **sobrevive** | muere |
| B01 | before-guards.ts | `blockForcePush` fuera de `BEFORE_GUARDS` | muere | muere |
| C01 | guard-ts-parity.json | `ported` apunta a un guard TS inexistente | **sobrevive** | muere |

Puntuación: antes 12/25 (48 %); después 25/25 (100 %). Ningún mutante equivalente ni CRASHED.

Los supervivientes no eran equivalentes:
- P01, P11, S05 son fallo abierto de seguridad: una clave legible por el grupo firmaría, un log
  que no es de la persona se escribiría, y wrap ejecutaría el hook sin la copia de su entrada.
- P03, P05 y P14 son límites: la suite no probaba 31/32 ni un id de 13 hex.
- P04, P07 y T04 cambian el formato de la línea: con P07 el mismo bloqueo da otro `cmd_hmac` según
  llegue en JSON o en texto; con T04 todos los bloqueos TS comparten `cmd_hmac`.
- P12 y P13 dan cifras falsas en `report`: la suite solo probaba `--since ayer` (inválido) y un
  caso 1 FP + 1 TP, que da 50 % con o sin la inversión.
- C01: la paridad compara decisiones, no nombres, así que un nombre TS mal escrito pasaba.

## TDD (rojo contra mutante)

Cada test nuevo, sobre la copia mutada (`bats`/`bun` en la copia):

```
P01  not ok  P01 seguridad: clave legible por el grupo (0640) → cmd_hmac vacío
P03  not ok  P03 límite: clave de 31 caracteres no firma; la de 32 sí
P04  not ok  P04: la redacción conserva la clave y tapa solo el valor
P05  not ok  P05 límite: un token de 32 caracteres se tapa; uno de 31 no
P07  not ok  P07: el HMAC es de la orden, venga en JSON del hook o en texto
P11  not ok  P11 fallo cerrado: un log que no es un fichero normal de esta persona no se escribe
P12  not ok  P12: --since filtra hacia delante, no hacia atrás
P13  not ok  P13: la tasa FP cuenta los falsos positivos, no los verdaderos
P14  not ok  P14 ancla: un id con más de 12 hex es de uso incorrecto (2), no «no existe» (1)
S04  not ok  S04: el motivo es la primera línea no vacía del hook
S05  not ok  S05 fallo cerrado: sin fichero temporal, wrap sale 2 y no ejecuta el hook
T04  (fail)  T04: cmd_hmac es el HMAC-SHA256 de la orden bloqueada con la clave local
C01  (fail)  B01/C01: cada guard portado en la paridad está en BEFORE_GUARDS con ese nombre
```

Sin mutar, las dos suites nuevas pasan en la copia y en la rama.

## Defecto real (arreglado)

`recordGuardBlock` (`.opencode/plugins/lib/guard-blocks.ts`) mandaba siempre
`{"tool_input": {"command": …}}`. En un bloqueo de `edit`/`write` (tdd-gate,
block-gitignored-references, data-sovereignty-gate) la orden es `""`, así que `command_of` de
Python caía a `json.dumps` y firmaba la constante `{"command": ""}`: todos los bloqueos de edición
compartían `cmd_hmac`, no se podían distinguir ni etiquetar por caso, y con el opt-in la entrada
guardada era `{"command": ""}`. El hook bash firma la ruta del fichero. La spec (AC-4) pide una
línea por bloqueo con `cmd_hmac` de la entrada; no fija nada distinto para TS, así que alinear
ambos motores no cambia un comportamiento acordado.

Arreglo: sin orden, el corredor TS manda `{"file_path": <ruta>}`. Test
`defecto: un bloqueo de edit firma la ruta del fichero, como en bash`:

```
rojo (1e22d1fc4):  Expected: "/w/src/a.ts"  Received: "{"command": ""}"   2 pass 1 fail
verde (rama):      18 pass 0 fail (las tres suites TS)
```

## Observación sin arreglo (propuesta)

`scripts/guard-blocks.sh wrap` no tiene consumidor: ningún hook de `.claude/settings.json` se
envuelve con él, así que hoy los bloqueos de los hooks bash no se registran y la tasa de falsos
positivos solo ve el motor TS. Conectarlo toca `settings.json` (ruta vetada a esta auditoría) y
el despachador de S3; queda como propuesta para la orquestadora.
