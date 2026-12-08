# Auditoría de mutación — PR #1705 (SE-510 S1: banco de medida de hooks y presupuesto)

Fecha: 2026-12-01. SHA auditado: `d1547e89f` (fusión de #1705 en `origin/main`).
Código bajo prueba: `scripts/hook_dispatch_bench.py`, `scripts/hook-dispatch-bench.sh` y
`config/hook-call-budget.json`. Todo el código lo trajo la PR, así que el alcance es el fichero entero.
Suite base: `tests/bats/test-se510-hook-dispatch-bench.bats` (15 tests, en verde en la rama).
Suite nueva: `tests/bats/test-se510-banco-mutantes.bats` (17 tests, en verde en la rama).
Spec: `docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md` (D4 y Apéndice A).

Método: 31 mutantes dirigidos. Cada uno es una sustitución de texto exacta (debe aparecer una sola
vez) aplicada a una copia de `scripts/` y `config/` en un directorio temporal fuera del worktree.
Cada suite corre con `bats` sobre cada copia. Un mutante está KILLED si la suite sale con un código
distinto de 0. No hubo CRASHED: los tracebacks que se ven en las salidas son de las aserciones
`assert` de los tests, no del banco. M01-M30 se aplican al código de `d1547e89f`. M31 deshace el
arreglo de esta auditoría (ver «Defecto real»).

## Resultado

| Mutante | Qué rompe | Suite base | Base + nueva |
|---|---|---|---|
| M01 | `*` deja de ser comodín del matcher | muere (1) | muere |
| M02 | `re.fullmatch` → `re.match` (sin ancla final) | muere (1, 2, 3, 6) | muere |
| M03 | `re.fullmatch` → `re.search` (sin anclas) | muere (1, 2, 3, 6) | muere |
| M04 | un matcher que no es una regex válida casa con todo (fallo abierto) | **sobrevive** | muere (n2) |
| M05 | un grupo sin clave `matcher` deja de casar | **sobrevive** | muere (n1) |
| M06 | un hook sin `type` no se lanza | **sobrevive** | muere (n3) |
| M07 | se lanzan hooks que no son `command` (p. ej. `prompt`) | **sobrevive** | muere (n4) |
| M08 | entrada idéntica en cada vuelta | muere (2) | muere |
| M09 | `tool_name` fijo a `Bash` sea cual sea la herramienta | **sobrevive** | muere (n5) |
| M10 | `HOME` sin aislar | muere (3) | muere |
| M11 | CPU = solo `ru_utime` (sin `sys`) | **sobrevive** | muere (n6) |
| M12 | un hook agotado por el plazo cuenta como exit 0 | **sobrevive** | muere (n8) |
| M13 | plazo por hook ×100 (30 s → 3000 s) | **sobrevive** | muere (n8) |
| M14 | `exit2` cuenta cualquier salida distinta de 0 | **sobrevive** | muere (n7, n8) |
| M15 | `nonzero` ignora las señales (`rc > 0`, deja fuera el -9) | **sobrevive** | muere (n8) |
| M16 | p95 con el rango desplazado +1 | muere (2-6, 8, 10-12) | muere |
| M17 | p95 con `floor` en vez de `ceil` | **sobrevive** | muere (n12) |
| M18 | límite de pared estricto (`<` en vez de `<=`) | **sobrevive** | muere (n13) |
| M19 | límite de CPU estricto (`<` en vez de `<=`) | **sobrevive** | muere (n14) |
| M20 | regresión frente al paralelo con el signo invertido (`1 - r`) | **sobrevive** | muere (n13, n15) |
| M21 | reducción de CPU con el signo invertido (`1 + r`) | muere (12) | muere |
| M22 | `check` pasa con que pase una fila (`any`) | muere (9, 11, 12) | muere |
| M23 | el fallo cerrado sale con 1 en vez de 2 | muere (7, 13, 14) | muere |
| M24 | un booleano se acepta como número (presupuesto o `cpu_mean_ms`) | **sobrevive** | muere (n16) |
| M25 | las muestras de pared no se validan por tipo | **sobrevive** | muere (n17) |
| M26 | `rounds 0` se acepta (límite −1) | **sobrevive** | muere (n9) |
| M27 | modos serie y paralelo invertidos | muere (6) | muere |
| M28 | settings sin bloque `hooks` no falla cerrado | **sobrevive** | muere (n10) |
| M29 | `--project-dir` inexistente no falla cerrado | **sobrevive** | muere (n11) |
| M30 | el envoltorio bash se traga el código de salida | muere (7, 9, 11-14) | muere |
| M31 | en paralelo, el plazo cuenta desde que se espera a cada hook (código de #1705) | **sobrevive** | muere (n8) |

Los números entre paréntesis son los tests que lo matan: sin prefijo, de la suite base; con `n`,
de la suite nueva.

Puntuación: antes **11/31 (35 %)**; después **31/31 (100 %)**. Ninguno es EQUIVALENT ni CRASHED.

La suite base cubre bien `check` en sus casos de fallo y el ancla del matcher. Le faltaban los
bordes (igualdad con el límite, p95 con un número de muestras que no es múltiplo de 20), la
validación de tipos y todo lo que afecta a `run`: qué hooks se lanzan, la entrada de herramientas
distintas de Bash, la CPU de sistema, el recuento de `exit2` y `nonzero`, y el plazo por hook.

M04 fija lo que el código decide hoy: un matcher que no es una regex válida no suma hooks. El
Apéndice A dice `re.fullmatch(matcher, tool)` y no aclara este caso. Si Claude Code tratara un
matcher inválido de otra forma, el recuento de A1 se desviaría. Queda como pregunta abierta para S3
(la tabla del despachador debe coincidir con `settings.json`, AC-6).

## Defecto real (arreglado)

En `one_round`, en modo paralelo, cada hook recibía su plazo como
`time.monotonic() + HOOK_TIMEOUT_S` en el momento de esperarlo. Si el primer hook se colgaba, el
banco lo cortaba a los 30 s y solo entonces daba al segundo otros 30 s, aunque llevaba 30 s en
marcha. Con N hooks colgados, la pared en paralelo llegaba a N × 30 s en lugar de 30 s, y se
inflaba justo la medida que D4 compara con la línea base en paralelo. Arreglo: un único plazo,
fijado al lanzar los hooks de la vuelta (`scripts/hook_dispatch_bench.py`, `one_round`). No cambia
ningún comportamiento acordado en la spec, ni el presupuesto ni sus cifras.

Rojo contra el código de `d1547e89f` (test n8 de la suite nueva):

```
not ok 8 M12 M13 M15: en paralelo cada hook colgado se corta a los 30 s desde su lanzamiento y cuenta como no cero
# AssertionError: {'tool': 'Bash', 'rounds': 1, 'hooks': 3, 'parallel': {'wall_ms': [60016.99],
#   'cpu_ms': [19.57], 'wall_p95_ms': 60016.99, 'wall_mean_ms': 60016.99, 'cpu_mean_ms': 19.57,
#   'exit2': 0, 'nonzero': 2}}
```

Verde tras el arreglo: `ok 8` (pared de unos 30 s). Las dos suites juntas: 32/32 en verde.

## Propuesta (no aplicada)

Cuando el plazo corta un hook, `os.kill(pid, 9)` mata solo el shell que lo lanzó. Si el hook es
`bash x.sh` y dentro corre otro proceso, ese nieto queda huérfano y sigue vivo: su CPU no entra en
la medida y puede seguir consumiendo durante las vueltas siguientes. El test n8 lo evita lanzando
los hooks con `exec`. Arreglo propuesto: lanzar cada hook en su propio grupo
(`start_new_session=True`) y cortar con `os.killpg`. No lo aplico en esta auditoría porque no hay
un mutante que lo mida y porque cambia cómo se reparte la CPU de los hijos. Mejor que lo decida
la PR de S3/S4, que es la que usará el banco para medir.

## TDD (rojo contra mutante)

Cada test nuevo falla contra su superviviente. Salida de `bats` sobre la copia mutada, solo los
tests en rojo:

```
M04  not ok 2 M04: un matcher que no es regex válida no casa (no suma hooks)
M05  not ok 1 M05: un grupo sin clave matcher casa con todas las herramientas
M06  not ok 3 M06: un hook sin type se lanza como command
M07  not ok 4 M07: un hook de type prompt no se lanza ni cuenta como proceso
M09  not ok 5 M09: la entrada lleva el tool_name y el tool_input de la herramienta medida (Edit)
M11  not ok 6 M11: la CPU incluye el tiempo de sistema de los hijos (sys, no solo user)
M12  not ok 8 M12 M13 M15: en paralelo cada hook colgado se corta a los 30 s desde su lanzamiento…
M13  not ok 8 (ídem)
M14  not ok 7 M14: exit2 cuenta solo los exit 2; nonzero cuenta el exit 1 también; not ok 8
M15  not ok 8 (ídem)
M17  not ok 12 M17: p95 por rango más cercano con 10 muestras toma la décima (una cola de 400 rompe)
M18  not ok 13 M18: pared p95 igual al límite (150 ms) pasa
M19  not ok 14 M19: CPU igual al tope (730 x 0,5 = 365 ms) pasa
M20  not ok 13 M18…; not ok 15 M20: pared un 5 % peor que la línea base en paralelo cabe en el 10 %
M24  not ok 16 M24: un booleano en el presupuesto o en cpu_mean_ms no es un número (exit 2)
M25  not ok 17 M25: muestras de pared que no son números fallan cerrado (exit 2)
M26  not ok 9 M26: rounds 0 falla cerrado (exit 2), no da un resumen vacío
M28  not ok 10 M28: settings sin bloque hooks o con hooks que no es objeto falla cerrado (exit 2)
M29  not ok 11 M29: project-dir inexistente falla cerrado (exit 2) con motivo
M31  not ok 8 M12 M13 M15: en paralelo cada hook colgado se corta a los 30 s desde su lanzamiento…
```

Coste: el test n8 tarda unos 30 s (es el plazo real del banco, que no se puede configurar), y n6
lee 100 MiB de `/dev/urandom` (unos 0,5 s de CPU de sistema).
