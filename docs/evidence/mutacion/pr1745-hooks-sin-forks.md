# Auditoría de mutación — PR #1745 (task-lifecycle y otel-emit sin procesos auxiliares)

Fecha: 2026-12-01. Objeto: commit 51b66b7d8 de `origin/main`, auditado sobre 5c0dccea0 (sin
cambios posteriores en los dos ficheros). Alcance: las líneas que cambió la PR.

- `.claude/hooks/task-lifecycle.sh`: lectura de stdin con `IFS= read -r -d '' -t 3`, salida por
  stdin vacío y guarda textual `*'"hook_event_name"'*` antes de `savia-env.sh`, `jq` y `otel-emit.sh`.
- `scripts/otel-emit.sh`: `session_id` en bash puro (`${CLAUDE_SESSION_ID:-${OPENCODE_SESSION_ID:-}}`
  cortado a 8) en lugar de arrancar `python3`.

Suite base (los tests de la PR, 67, verde): `tests/test-hook-latency-fork-free.bats`,
`tests/test-otel-emit.bats`, `tests/test-task-lifecycle.bats`.
Suite nueva: `tests/test-hooks-sin-forks-mutantes.bats` (6 tests, verde).

Método: 25 mutantes dirigidos, cada uno una sustitución de texto exacta (una sola aparición)
sobre una copia de `.claude/hooks/` y `scripts/` en un directorio temporal, con las suites
copiadas al lado. El código de producción de la rama no se ha tocado.

Un hook de registro falla abierto cuando deja de registrar en silencio un evento de tarea real,
cuando se cuelga (el harness lo mata a los 5 s) o cuando registra lo que no es un evento. Los
mutantes T08, T10, T11, T12, T14 y T16 son de esa clase.

## Resultado

| Mutante | Qué rompe | Suite base | Base + nueva |
|---|---|---|---|
| T01 | invertir la guarda de `hook_event_name` | muere | muere |
| T02 | quitar la guarda (vuelve al camino con forks) | muere | muere |
| T03 | la guarda sale con 1 | muere | muere |
| T04 | stdin vacío sale con 1 | muere | muere |
| T05 | quitar la salida por stdin vacío | sobrevive | EQUIVALENTE |
| T06 | quitar `INPUT=""` (con `set -u`) | sobrevive | EQUIVALENTE |
| T07 | ancla: `hook_event_name` exigido al principio | muere | muere |
| T08 | guarda exige formato compacto `"hook_event_name":"` | **sobrevive** | muere |
| T09 | guarda sin comillas (más permisiva) | **sobrevive** | muere |
| T10 | `read` sin `-r` (procesa barras invertidas) | **sobrevive** | muere |
| T11 | `read` sin `-d ''` (solo la primera línea) | **sobrevive** | muere |
| T12 | `read` sin tiempo límite | **sobrevive** | muere |
| T13 | límite `-t 0` (no lee nada) | muere | muere |
| T14 | límite `-t 30` | **sobrevive** | muere |
| T15 | `read` sin `IFS=` (recorta bordes) | sobrevive | EQUIVALENTE |
| T16 | `\|\| exit 0` tras `read` (EOF descarta el evento) | muere | muere |
| O01 | vacío deja de contar como ausente (`-` en vez de `:-`) | muere | muere |
| O02 | prioridad invertida (OpenCode antes que Claude) | **sobrevive** | muere |
| O03 | sin respaldo `OPENCODE_SESSION_ID` | muere | muere |
| O04 | corte a 7 | muere | muere |
| O05 | corte a 9 | muere | muere |
| O06 | sin corte | muere | muere |
| O07 | últimos 8 en vez de los primeros | muere | muere |
| O08 | sin default interior (`set -u` revienta sin sesión) | muere | muere |
| O09 | volver a `python3` | muere | muere |

Ningún CRASHED: los 25 pasan `bash -n`.

Puntuación (sobre 22 no equivalentes): antes 15/22 (68 %); después 22/22 (100 %).
Sobre los 25 en bruto: antes 15/25, después 22/25.

### Equivalentes

- **T05**: con stdin vacío la guarda siguiente también sale con 0 sin forks; la línea solo
  ahorra una comparación. Sin diferencia observable.
- **T06**: bash 5.x asigna la variable de `read` también en EOF (rc 1) y en tiempo agotado
  (rc 142); comprobado con bash 5.3.9 (`[]` en ambos casos), así que `set -u` nunca ve
  `INPUT` sin definir. En bash 3.2 no se ha verificado.
- **T15**: con una sola variable y `-d ''`, el `IFS` por defecto solo recorta espacios y saltos
  de línea de los extremos del documento; en JSON ese espacio es insignificante y el contenido
  de los valores no cambia.

## Suite nueva (mutante → test que lo mata)

| Test | Mata |
|---|---|
| 1 «T08 formato: hook_event_name con espacio tras los dos puntos se registra» | T08 |
| 2 «T10 escape: subject con comillas escapadas llega intacto al log» | T10 |
| 3 «T11 multilínea: un evento JSON indentado se lee entero y se registra» | T11, T08 |
| 4 «T12/T14 límite: stdin abierto sin datos no cuelga el hook más de 3 s» (FIFO con escritor abierto, `timeout 6`) | T12, T14 |
| 5 «T09 negativo: un evento que solo menciona hook_event_name sin comillas no se registra» | T09 |
| 6 «O02 prioridad: con las dos variables, session_id sale de CLAUDE_SESSION_ID» | O02 |

Fragilidad que sigue presente: O01 y O03 solo los mata el test de la PR «session_id se resuelve
sin arrancar python3», y O09 solo ese mismo test (su marca `python-used`).

## TDD (rojo contra mutante, verde contra el código)

Rojo (salida de `bats` de la suite nueva sobre cada copia mutada):

```
T08  not ok 1 T08 formato: hook_event_name con espacio tras los dos puntos se registra
T08  not ok 3 T11 multilínea: un evento JSON indentado se lee entero y se registra
T09  not ok 5 T09 negativo: un evento que solo menciona hook_event_name sin comillas no se registra
T10  not ok 2 T10 escape: subject con comillas escapadas llega intacto al log
T11  not ok 3 T11 multilínea: un evento JSON indentado se lee entero y se registra
T12  not ok 4 T12/T14 límite: stdin abierto sin datos no cuelga el hook más de 3 s
T14  not ok 4 T12/T14 límite: stdin abierto sin datos no cuelga el hook más de 3 s
O02  not ok 6 O02 prioridad: con las dos variables, session_id sale de CLAUDE_SESSION_ID
```

Verde: las 6 pruebas pasan sobre la rama; las cuatro suites juntas, 73/73.

## Defecto encontrado

La guarda de la PR es textual. Un evento sin el campo `hook_event_name` pero con ese texto
entre comillas como valor de otro campo la pasa, y el hook registra un `created` vacío:

```
$ CLAUDE_PROJECT_DIR=$d bash .claude/hooks/task-lifecycle.sh \
    <<<'{"tool_name":"Grep","tool_input":{"pattern":"hook_event_name"}}'
{"ts":"…","action":"created","id":"","subject":"","team":"","teammate":""}
```

Lo mismo con `"hook_event_name":""` o `null`. Contradice el comentario de la propia PR («sin
hook_event_name no hay evento que registrar») y el test «pass-through: event without
hook_event_name writes no log». Alcance real bajo: `settings.json` solo registra el hook en
TaskCreated y TaskCompleted, que siempre traen el campo; se alcanza con el banco de latencia
o una invocación manual con otra entrada.

Arreglo: `[[ -z "$EVENT" ]] && exit 0` tras extraer `EVENT` con `jq`. No se ha aplicado en esta
rama: `.claude/hooks/` es fichero sensible y el agente no puede editarlo. Va como parche para la
orquestadora en `~/.savia/intensivo/parches/mut-1745-hooks-sin-forks.patch` (hook + dos tests,
«defecto: …» y «defecto negativo: …»). Rojo de esos dos tests contra el código actual:

```
not ok 1 defecto: el texto "hook_event_name" como valor, sin el campo, no registra un created fantasma
#   `[ ! -s "$LOG" ]' failed
not ok 2 defecto negativo: hook_event_name vacío o null no registra; TaskCreated sí
#   `[ ! -s "$LOG" ]' failed
```

Verde con el parche aplicado sobre una copia: las cuatro suites, 75/75.
