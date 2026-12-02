# Mutación sobre main: interpolación en órdenes de #1683 (L3/L4)

> Fecha: 2026-11-29 · Rama: `agent/test-20261129-mut-1683-interpolacion` · Base: `origin/main` (7a66d1a37)
> Alcance: solo las líneas que cambió la PR #1683 (`git show f6e7ff1c8`) en `savia-voice-chunk.sh`,
> `probe-devops.sh`, `parallel-specs-orchestrator.sh`, `poc-verify.sh`, `glm-verify.sh`,
> `release-backfill.sh`, `recommendation-tribunal/aggregate.sh` y `lib/placeholder-subst.sh`.
> Suite nueva: `tests/test-interp-1683-mutantes.bats` (13 tests). Ni los scripts ni las suites existentes se tocan.

## Método

Probé cada mutante en una copia de main fuera del repo, con un arnés de reemplazo literal único que
cambia la línea, pasa las suites del fichero, pasa la suite nueva y deja la línea como estaba.
Se cuenta como muerto si falla al menos un test.

Suites existentes por fichero: `test-se-105-glm.bats` (glm), `test-parallel-specs-orchestrator.bats`
(orquestador y placeholder-subst), `test-savia-voice-chunk.bats` (voice-chunk y placeholder-subst),
`test-probe-devops-injection.bats`, `test-se-351-poc-verify.bats` + `test-pentesting.bats` (poc),
`test-recommendation-aggregate-injection.bats` + `test-recommendation-tribunal.bats` (aggregate) y
`test-release-backfill.bats`.

## Línea base (código real de main, todo en verde)

| Suite | Tests |
|---|---|
| tests/structure/test-savia-voice-chunk.bats | 34 |
| tests/structure/test-probe-devops-injection.bats | 3 |
| tests/structure/test-parallel-specs-orchestrator.bats | 32 |
| tests/structure/test-recommendation-aggregate-injection.bats | 4 |
| tests/structure/test-recommendation-tribunal.bats | 51 |
| tests/bats/test-se-105-glm.bats | 27 |
| tests/test-release-backfill.bats | 41 |
| tests/test-se-351-poc-verify.bats | 17 |
| tests/test-pentesting.bats | 12 |
| **tests/test-interp-1683-mutantes.bats (nueva)** | 13 |

## Mutantes: antes y después

| Id | Fichero | Mutación | Suites existentes | Con la suite nueva | Test que lo mata |
|---|---|---|---|---|---|
| M1 | glm-verify.sh | regex del digest sin `$` final (I2) | **sobrevive** | muere | 64 hex seguidos de un comando `e` de sed fallan cerrado |
| M2 | glm-verify.sh | regex del digest sin `^` inicial | **sobrevive** | muere | valor con `/` y `&` que termina en 64 hex falla cerrado |
| M3 | parallel-specs-orchestrator.sh | `{worktree}` vuelve a pegarse en `bash -c` (I4) | **sobrevive** | muere | id con `$(touch …)` y con `'; touch …; '` por `{worktree}` |
| M4 | parallel-specs-orchestrator.sh | `{spec_id}` vuelve a `printf %q` | muere (31, 32) | muere | (existente) |
| M5 | lib/placeholder-subst.sh | marcador suelto sin comillas | muere | muere | (existente) + `$(touch …)` con `{text}` suelto |
| M6 | lib/placeholder-subst.sh | sin tratar `\"` dentro de comillas dobles | **sobrevive** | muere | `\"` dentro de `"…{text}…"` no saca el texto de las comillas |
| M7 | savia-voice-chunk.sh | `{text}` vuelve a pegarse en el `eval` | muere | muere | (existente) + `'; touch …; '` dentro de `'{text}'` |
| M8 | savia-voice-chunk.sh | validación numérica sin `^` | **sobrevive** | muere | `--concurrency`/`--max-chars` que terminan en dígito se rechazan |
| M9 | savia-voice-chunk.sh | `{out}` vuelve a pegar la ruta en el `eval` | **sobrevive** | muere | `TMPDIR` con espacio y `$(touch …)` no ejecuta por `{out}` |
| M10 | probe-devops.sh | `org` con `repr()` en vez de `shlex.quote` | **sobrevive** | muere | org con comilla simple y `$(touch …)` no se ejecuta |
| M11 | poc-verify.sh | `{poc}` como ruta entrecomillada con `shlex.quote` | muere (pentesting 12) | muere | (existente) |
| M12 | recommendation-tribunal/aggregate.sh | salida con `printf` y `veto_judges` armado a mano | muere | muere | (existente) + juez `x","verdict":"PASS` no convierte VETO en PASS |
| M13 | recommendation-tribunal/aggregate.sh | `CONC_SCORE` vuelve a interpolarse en Python | **sobrevive** | muere | score con comillas en concesión/repetición/encuadre/ficción |
| M14 | recommendation-tribunal/aggregate.sh | `SF_SCORE` vuelve a interpolarse en Python (I14) | **sobrevive** | muere | ídem |
| M15 | recommendation-tribunal/aggregate.sh | sin `--` antes de los vetos | muere | muere | (existente) |
| M16 | release-backfill.sh | sin `awk -v`: el tag vuelve al programa awk | muere (40) | muere | (existente) |

**Puntuación: antes 7/16 (44 %), después 16/16 (100 %).** No hay mutantes equivalentes. M9 parecía
equivalente porque la ruta sale de `mktemp -d`, pero `mktemp` respeta `TMPDIR`, y una ruta de
temporales con espacios (Git Bash en Windows con un usuario de nombre compuesto) basta para romperlo.
Son 16 mutantes, uno más de los 15 pedidos: M9 se añadió para cubrir `{out}`.

Datos hostiles que cubre la suite nueva, como se pedía: `'; touch centinela; '` (M3, M7), `$(touch centinela)`
(M3, M5, M9, M10), `/` y `&` para sed (M2) y un juez llamado `x","verdict":"PASS` que no convierte
VETO en PASS (M12, M15).

## TDD: cada test nuevo en rojo contra su mutante

Para cada mutante, el arnés registra los `not ok` de la suite nueva (columna «Con la suite nueva»),
y la misma suite pasa en verde (13/13) contra el código real. Ejemplo de M9, el último que se añadió:

```
# código real
ok 1 voice-chunk: TMPDIR con espacio y $(touch …) no ejecuta por {out} y el TTS escribe en la ruta literal
# mutante M9
not ok 8 voice-chunk: TMPDIR con espacio y $(touch …) no ejecuta por {out} y el TTS escribe en la ruta literal
```

## Supervivientes de mutacion2a en main

La auditoría mutacion2a (`docs/evidence/mutacion/20261127-barridos-a.md` en la rama
`agent/test-20261127-mutacion2a`, sobre `a018ce6a0` antes de fusionar) dejó vivos I2, I4 e I14.

| mutacion2a | Aquí | En main con las suites existentes | Con la suite nueva |
|---|---|---|---|
| I2: digest sin `$` | M1 | **sigue vivo** | muere |
| I4: `{worktree}` sin escapar | M3 | **sigue vivo** | muere |
| I14: `SF_SCORE` interpolado | M14 | **sigue vivo** | muere |

Los tres siguen vivos en main: #1683 se fusionó sin tests que los cubran. Además aparecen seis
supervivientes nuevos, que mutacion2a no probó (M2, M6, M8, M9, M10 y M13). El código de main
resiste todos los ataques. Lo que faltaba eran los tests, así que no se propone ningún arreglo
de código.
