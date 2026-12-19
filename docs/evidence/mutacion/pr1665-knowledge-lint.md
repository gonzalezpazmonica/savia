# Auditoría de mutación: PR #1665 (lint de memoria, carpeta derivada y fallo cerrado)

Fecha: 2026-11-30. Objeto: commit 8268716ea en `origin/main`, solo las líneas que cambió en
`scripts/knowledge-lint.sh`: `default_memory_dir`, la asignación de `MEMORY_DIR` y la guarda de
fallo cerrado de `main` (mensaje en stderr y `exit 3`).
Suite base: `tests/test-knowledge-lint.bats` (19 tests, verde).
Suite nueva: `tests/test-knowledge-lint-mutantes.bats` (5 tests, verde).
Lecciones aplicadas: L10 (fail-open: un error se lee como «pasa») y L8 (el detector dice «sin
problemas» sin haber mirado).

Método: 24 mutantes dirigidos. Cada uno es una sustitución literal con una sola aparición,
aplicada a una copia mínima del árbol bajo `~/.cache/quema-tmp/mut-1665-knowledge-lint/`: el
script, `context-rotation.sh`, el comando `.opencode/commands/knowledge-lint.md`,
`session-memory-protocol.md` y las dos suites. Cada copia corre las dos suites con bats desde la
raíz de la copia, como en CI. El código de producción no se ha tocado: el script está en la PR
abierta #1743.

Solapamiento con #1743: esa PR ya auditó parte del fallo cerrado de #1665 (F1-F8, equivalentes a
M02, M03, M12, M13, M17 y M19-M21 de aquí) con su propia suite, que aún no está en main. Esta
auditoría es independiente: su suite mata M12 sin depender de #1743.

## TDD contra el padre

`tests/test-knowledge-lint.bats` (versión de 8268716ea) contra `8268716ea^`: 5 de 19 en rojo
(tests 4, 5, 7, 8 y 9). Los 14 restantes en verde son correctos: o no tocan el cambio (1-3 y 10-19)
o, como el 6 («carpeta vacía existente sale con 0»), ya se cumplían antes. El 6 no discrimina.

`tests/test-knowledge-lint-mutantes.bats` contra `8268716ea^`: 5 de 5 en rojo.

## Resultado

Mata = la suite falla contra el mutante. Los tests nuevos van numerados según la lista de abajo.

| Mutante | Qué rompe | Base | Test nuevo que lo mata |
|---|---|---|---|
| M01 | vuelve la ruta fija `-home-monica-claude` | muere (7, 9) | 3, 4, 5 |
| M02 | carpeta ausente sale con 0 | muere (4, 5, 8) | 1, 2 |
| M03 | carpeta ausente sale con 1 | muere (4, 5, 8) | 1, 2 |
| M04 | carpeta ausente sale con 2 | muere (4, 5, 8) | 1, 2 |
| M05 | sin `exit`: sigue, cuenta 0 y da HEALTHY | muere (4, 5, 8) | 1, 2 |
| M06 | `exit 3` → `return 3` | sobrevive | **equivalente** (ver abajo) |
| M07 | sin la línea `ERROR: …` con la ruta | **sobrevive** | 1, 2 |
| M08 | sin la línea «No se ha revisado nada» | muere (4) | 1 |
| M09 | la línea `ERROR` va a stdout | **sobrevive** | 1, 2 |
| M10 | «No se ha revisado nada» va a stdout | **sobrevive** | 1 |
| M11 | el error no dice qué ruta falta | **sobrevive** | 1, 2 |
| M12 | `-d` → `-e`: un fichero cuenta como carpeta | **sobrevive** | 2 |
| M13 | condición de la guarda invertida | muere (10 tests) | 1-5 |
| M14 | guarda eliminada (`if false`) | muere (4, 5, 8) | 1, 2 |
| M15 | guarda solo con `--fix` | muere (4, 5, 8) | 1, 2 |
| M16 | `${MEMORY_DIR-…}`: `MEMORY_DIR=` vacío no cae al defecto | **sobrevive** | 3 |
| M17 | ignora `MEMORY_DIR` del entorno | muere (6, 10-14) | 1, 2 |
| M18 | slug desde `$PWD` en vez de la raíz del repo | **sobrevive** | 4 |
| M19 | slug: solo `/` pasa a `-` | muere (7) | 3, 4, 5 |
| M20 | slug sin `/g` | muere (7) | 3, 4, 5 |
| M21 | slug conserva `_` y `.` | muere (7) | 3, 4, 5 |
| M22 | sin el sufijo `/memory` | muere (7) | 3, 4, 5 |
| M23 | `$HOME` fijo a `/home/<usuario>` | muere (7) | 3, 4, 5 |
| M24 | `printf '%s'` → `echo` en el slug | sobrevive | **equivalente** (ver abajo) |

Tests nuevos:
1. Carpeta ausente: sale con 3, el error va a stderr con la ruta exacta y el aviso, y stdout no
   trae ni el mensaje, ni «Items checked», ni HEALTHY.
2. `MEMORY_DIR` que es un fichero: sale con 3 y lo nombra en stderr.
3. `MEMORY_DIR=` vacío cae a la carpeta derivada del repo.
4. La carpeta por defecto no depende del directorio de trabajo.
5. La carpeta por defecto analiza lo que hay: un huérfano en ella da 1 y NEEDS ATTENTION.

Por qué importan M07 y M09-M11: el único consumidor, `context-rotation.sh` (semanal,
l.141-150), ejecuta `lint_output=$(bash "$lint_script" 2>&1 || true)` y guarda las últimas 10
líneas en el resumen. Descarta el código de salida, así que el mensaje es la única señal del
fallo cerrado que llega a una persona. La suite base solo comprobaba la segunda línea, y en la
salida combinada.

Puntuación: suite base 15/24; base + nueva 22/24, y los 2 restantes son equivalentes:
**0 supervivientes no equivalentes**.

`scripts/mutation-audit.sh --mutants 10` como contraste: 0 muertos, 8 vivos y 2 equivalentes. Todos
caen en las l.102-127 (`check_index_size` y `check_stale_memories`). El generador no apunta a las
líneas del diff, así que ninguno toca el alcance de #1665. Fuera de alcance; quedan anotados.

## Equivalentes

- **M06** `return 3` en vez de `exit 3`: la guarda está dentro de `main`, y `main "$@"` es la
  última orden del script. El estado de `main` es el estado de salida del proceso (3 en ambos
  casos), y no se ejecuta nada después. Solo dejaría de ser equivalente si alguien hiciera `source`
  del script, cosa que nadie hace.
- **M24** `echo "$REPO_ROOT"` en vez de `printf '%s'`: `REPO_ROOT` sale de `cd … && pwd` y siempre
  es absoluto (empieza por `/`), así que `echo` no puede leerlo como opción. Bash no interpreta
  `\` sin `-e` ni `xpg_echo`. El salto de línea que añade `echo` queda fuera de lo que `sed`
  sustituye y lo quita `$(…)`. El slug sale igual.

## TDD (rojo contra mutante)

Salida de `bats tests/test-knowledge-lint-mutantes.bats` contra cada mutante que la base dejaba
vivo (resumida):

```
M07  not ok 1 carpeta ausente: el error va a stderr con la ruta exacta y stdout no da ningún veredicto (M07, M09-M11)
     not ok 2 MEMORY_DIR que es un fichero y no una carpeta falla cerrado con 3 (M12)
M09  not ok 1 …; not ok 2 …
M10  not ok 1 carpeta ausente: el error va a stderr con la ruta exacta …
M11  not ok 1 …; not ok 2 …
M12  not ok 2 MEMORY_DIR que es un fichero y no una carpeta falla cerrado con 3 (M12)
M16  not ok 3 MEMORY_DIR vacío cae a la carpeta derivada del repo (M16)
M18  not ok 4 la carpeta por defecto no depende del directorio de trabajo (M18)
```

Contra el código real, las dos suites están en verde (24/24).

## Defecto real (no corregido aquí: el script está en la PR abierta #1743)

**Una carpeta sin permiso de lectura da HEALTHY con salida 0 y 0 elementos revisados** (L8 + L10).
La guarda de #1665 solo comprueba `-d`. Con la carpeta en `chmod 000`, `[[ -f MEMORY.md ]]` es
falso, cada `find … 2>/dev/null` no devuelve nada y el resumen dice:

```
$ chmod 000 m; MEMORY_DIR=m bash scripts/knowledge-lint.sh
  Items checked:  0
  Errors:         0
  Warnings:       0
  Status:         HEALTHY
rc=0
```

Con permisos `-wx` (se puede entrar, no listar), el índice se revisa pero los `find` fallan en
silencio. Así se pierden los ficheros sin listar, el `evidence_type` y las memorias caducadas, y
el veredicto no avisa de que la revisión fue parcial.

Arreglo propuesto (para #1743 o una PR posterior, con test en rojo primero):
`[[ -d "$MEMORY_DIR" && -r "$MEMORY_DIR" && -x "$MEMORY_DIR" ]]` en la guarda, con salida 3. Los
`find` no deberían tragarse su error con `2>/dev/null`: si `find` falla, que cuente como error.

**Decisión de diseño pendiente** (no es mutante: es el contrato del test 6 de la base): una carpeta
existente pero vacía da HEALTHY con «Items checked: 0». Bajo L8, «0 revisados y sano» es la
firma de no haber mirado. Que sea legítimo, porque la memoria de un proyecto nuevo está vacía, o
que deba avisar, lo decide la operadora. Por eso no hay aquí ningún test que lo fije en ningún
sentido.

Observación de L10 en el consumidor: `context-rotation.sh:145` hace `|| true`, así que el `exit 3`
de #1665 nunca llega a nadie como código de salida. Solo llega el texto. Queda fuera del alcance de
esta auditoría.
