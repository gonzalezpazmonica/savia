# Auditoría de mutación — PR #1675 (roadmap validate 7b y labs-preregister)

Fecha: 2026-12-01. SHA auditado: `c0b46959a` (commit de #1675 en `origin/main`); árbol
auditado = `origin/main` en `5c0dccea0`, sin cambios posteriores en estos ficheros.
Alcance: las líneas que añadió #1675 en `scripts/roadmap.sh` (comprobación 7b, «no volver de
IMPLEMENTED», SE-378 §3) y en `scripts/labs-preregister.sh` (formato `L<n>`, existencia en
`labs/ROADMAP.md`, fallo cerrado sin Labs y fallo del commit no tragado).
Suites de la PR: `tests/test-roadmap-validate.bats` (62 tests) y
`tests/bats/test-labs-preregister.bats` (18 tests), verdes en la línea base.
Suite nueva: `tests/test-roadmap-labs-mutantes.bats` (22 tests).

Método: 34 mutantes dirigidos (sustitución de texto exacta, una aparición) aplicados a copias
del árbol bajo `~/.cache/quema-tmp/`; cada copia corre las suites con `bats -j 8`. Los mutantes
de labs-preregister corren siempre contra un Labs falso (repo git en `$BATS_TEST_TMPDIR`).
Ningún mutante dio CRASHED.

## Resultado sobre el código auditado

«Suite PR»: tests de #1675 que fallan. «+ nueva»: test de la suite nueva que lo mata
(fallos propios del mutante; los dos tests D1 fallan también sin mutar, ver abajo).

| Mutante | Qué rompe | Suite PR | + nueva |
|---|---|---|---|
| R01 | invertir la pertenencia al conjunto de estados previos | muere (58, 62) | muere (4, 12) |
| R02 | `>` → `>=`: compara también el mismo día | **sobrevive** | muere (3) |
| R03 | ancla en la IMPLEMENTED más tardía | muere (59-61) | muere |
| R04 | sin quitar el origen de la flecha (`APPROVED→`) | muere (60) | muere |
| R05 | sin limpiar paréntesis | muere (61) | muere |
| R06 | APPROVED fuera del conjunto previo | muere (60) | muere |
| R07 | IDEA fuera del conjunto previo | **sobrevive** | muere (1) |
| R08 | IMPLEMENTING fuera del conjunto previo | **sobrevive** | muere (2) |
| R09 | PROPOSED fuera del conjunto previo | muere (59, 61) | muere |
| R10 | conjunto previo sin anclas `^…$` | **sobrevive** | ver D1 |
| R11 | avisa pero no pone `ERR=1` | muere (59-61) | muere |
| R12 | invertir la condición de fallo | muere (18 tests) | muere |
| R13 | cabecera sin ancla `^` (`### …` cuenta) | **sobrevive** | muere (4) |
| R14 | estado = 4.º campo en vez del último | **sobrevive** | muere (5) |
| R15 | ancla en la primera IMPLEMENTED del fichero, no en la de fecha mínima | **sobrevive** | muere (6) |
| R16 | `st ~ /IMPLEMENT/`: IMPLEMENTING e IMPLEMENTED_* anclan | **sobrevive** | muere (7, 8) |
| R17 | sin frontera tras el id (`SE-375b` cuenta) | **sobrevive** | muere (9) |
| R18 | `-n "$REGRESS"` sin quitar espacios | sobrevive | EQUIVALENT |
| P01 | `^L[0-9]+$`: acepta L0 y L042 | **sobrevive** | muere (14, 15) |
| P02 | formato sin ancla `$` | **sobrevive** | muere (17) |
| P03 | formato sin ancla `^` | **sobrevive** | muere (18) |
| P04 | límite: como mucho dos cifras | **sobrevive** | muere (16) |
| P05 | `^L[1-9]+$`: sin ceros tras la primera cifra | **sobrevive** | muere (16) |
| P06 | búsqueda sin frontera derecha | muere (12) | muere |
| P07 | búsqueda sin frontera izquierda | **sobrevive** | muere (19) |
| P08 | invertir la existencia de la línea | muere (8 tests) | muere |
| P09 | sin comprobar que existe ROADMAP.md | **sobrevive** | muere (20) |
| P10 | sin comprobar que existe Labs | **sobrevive** | muere (21) |
| P11 | formato inválido sale con 0 | muere (5 tests) | muere |
| P12 | código del padre: traga el fallo del commit | muere (14) | muere (22) |
| P13 | fallo del commit sale con 0 | muere (14) | muere (22) |
| P14 | sin `git add` | muere (5 tests) | muere |
| P15 | `\|\|` → `&&` entre add y commit | muere (5, 14) | muere |
| P16 | línea inexistente sale con 0 | muere (11, 12) | muere |

Puntuación (33 no equivalentes): antes 16/33 (48 %); después 32/33 (97 %) sobre el código
auditado. R10 no se mata a propósito: es más fiel a la spec que el original (ver D1). Sobre el
código arreglado R06-R10 dejan de existir y su sitio lo ocupan F01-F09: 9/9 muertos.

Equivalente: **R18**. `REGRESS` sale de `awk … | sort -V | tr '\n' ' '`; sin vueltas atrás es la
cadena vacía y con ellas contiene ids. Quitar espacios antes de `-n` no cambia la decisión.

P09 y P10 eran fallo cerrado igualmente (salían 1 por la comprobación siguiente); lo que
cambiaba era el diagnóstico. Los tests 20 y 21 fijan el mensaje que dice qué falta.

## Defecto D1 (arreglado): estados no canónicos tras IMPLEMENTED pasaban

La spec dice (SE-378, línea 55): tras la primera IMPLEMENTED, «salidas legítimas
SUPERSEDED/RETIRED/REJECTED/DEFERRED». El código enumeraba los estados previos
(`IDEA|PROPOSED|APPROVED|IMPLEMENTING`) y dejaba pasar todo lo demás. El LOG.md real usa estados
fuera de la máquina (APPROVED_WITH_CONCERNS, IMPLEMENTED_PENDING_HUMAN_REVIEW,
READY_FOR_HUMAN_REVIEW, MERGED): `IMPLEMENTED` → `APPROVED_WITH_CONCERNS` no daba FAIL.

Arreglo: la condición pasa a lista cerrada de salidas,
`S[i] !~ /^(IMPLEMENTED|SUPERSEDED|RETIRED|REJECTED|DEFERRED)$/`. El LOG.md real sigue en
`PASS: planning state consistente`. Tests 10 y 11 (rojo antes, verde después) y 12 (las cuatro
salidas y una IMPLEMENTED repetida no son vuelta atrás, contra el exceso de celo).

Rojo sobre el código auditado:

```
not ok 10 D1: APPROVED_WITH_CONCERNS después de IMPLEMENTED es vuelta atrás (no es salida legítima)
#   `[ "$status" -ne 0 ]' failed
not ok 11 D1: IMPLEMENTED_PENDING_HUMAN_REVIEW después de IMPLEMENTED es vuelta atrás
#   `[ "$status" -ne 0 ]' failed
```

Verde con el arreglo: suite nueva 22/22; suites de la PR 62/62 y 18/18 (102/102 juntas).

### Mutantes del arreglo (código de la rama, las tres suites)

| Mutante | Qué rompe | Resultado |
|---|---|---|
| F01 | IMPLEMENTED repetida cuenta como vuelta atrás | muere (PR 62; nueva 4, 12) |
| F02 | SUPERSEDED deja de ser salida | muere (PR 58, 62; nueva 12) |
| F03 | RETIRED deja de ser salida | muere (nueva 12) |
| F04 | REJECTED deja de ser salida | muere (nueva 12) |
| F05 | DEFERRED deja de ser salida | muere (nueva 12) |
| F06 | invertir la lista de salidas | muere (PR 58, 62; nueva 4, 12) |
| F07 | lista sin anclas: IMPLEMENTED_* pasa como salida | muere (nueva 11) |
| F08 | lista sin ancla final | muere (nueva 11) |
| F09 | volver a admitir APPROVED_WITH_CONCERNS | muere (nueva 10) |

## TDD (rojo contra mutante)

Salida de `bats` de la suite nueva sobre cada copia mutada del código auditado:

```
R02  not ok 3 M-R02 boundary: el mismo día no se compara (IMPLEMENTED y APPROVED con igual fecha)
R07  not ok 1 M-R07: IDEA después de IMPLEMENTED es vuelta atrás
R08  not ok 2 M-R08: IMPLEMENTING después de IMPLEMENTED es vuelta atrás
R13  not ok 4 M-R13: una cabecera de nivel 3 dentro de una entrada no cuenta como estado
R14  not ok 5 M-R14: el estado es el último campo (cabecera «IMPLEMENTED APPROVED» con espacio)
R15  not ok 6 M-R15/R03: ancla en la IMPLEMENTED de fecha mínima aunque aparezca después en el fichero
R16  not ok 7 M-R16: IMPLEMENTING no ancla; volver de IMPLEMENTING a APPROVED no es vuelta desde IMPLEMENTED
     not ok 8 M-R16 boundary: IMPLEMENTED_PENDING_HUMAN_REVIEW no ancla
R17  not ok 9 M-R17 invalid: un id con sufijo (SE-375b) no es una iniciativa y no se evalúa
P01  not ok 14 M-P01: L0 no es una línea válida aunque aparezca en ROADMAP
     not ok 15 M-P01 boundary: L042 con cero a la izquierda se rechaza aunque aparezca en ROADMAP
P02  not ok 17 M-P02 invalid: --line 'L4.' no casa con L42 como patrón
P03  not ok 18 M-P03 invalid: --line 'Q|L42' no se acepta por alternancia
P04  not ok 16 M-P04/P05 boundary: L10 y L100 se aceptan si existen
P05  not ok 16 M-P04/P05 boundary: L10 y L100 se aceptan si existen
P07  not ok 19 M-P07: L7 no existe solo porque ROADMAP mencione XL7
P09  not ok 20 M-P09: sin ROADMAP.md el error lo dice (not found), no «does not exist»
P10  not ok 21 M-P10: sin Labs el error dice que Labs no está disponible
```

P02 y P03 eran los más serios: con el ancla quitada, `--line 'L4.'` o `--line 'Q|L42'` llegan
como patrón a `grep -E` y preregistran contra una línea que no es la pedida.

## Propuesta (sin arreglar: toca la spec)

- 7b agrupa por `$3`. Las cabeceras con fase (`## … SE-397 F4 IMPLEMENTED`, luego
  `## … SE-397 F5A PROPOSED`) contarían como vuelta atrás de SE-397 si una fase llega a
  IMPLEMENTED a secas. Hoy no ocurre (las fases usan IMPLEMENTED_PENDING_HUMAN_REVIEW). Decidir
  en SE-378 si la regla es por iniciativa o por fase.
- labs-preregister acepta la línea si `L<n>` aparece en cualquier parte de ROADMAP.md (prosa
  incluida), no solo como fila de la tabla de líneas. Endurecerlo pide fijar el formato de
  ROADMAP.md de Labs.
