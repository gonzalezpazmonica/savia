# Auditoría de mutación — PR #1664 (plano de control sin el libro de efectos retirado)

Fecha: 2026-11-29. Objeto: `scripts/savia-control.py` en `origin/main` (c1ee55877), con
alcance en las líneas que cambió 1368d9188 y en la función que las contiene: `classify()`,
incluida la `abandon()` que se borró (se siembra de nuevo como mutante).
Suite base: `tests/test-savia-control-reconcile.bats` (10 tests, verde).
Suite nueva: `tests/test-savia-control-1664-mutantes.bats` (9 tests, verde; tras la revisión de
corrección se añadieron los tests 7-9 y la aserción del test 5 parsea el diario).

Método: 19 mutantes dirigidos, cada uno una sustitución de texto aplicada a una copia del
script en un directorio temporal. Cada copia lleva su banco (`tests/fixtures/savia-control/`)
y corre las suites con bats. El código de producción no se ha tocado.

## Tests de #1664 contra el padre (1368d9188^)

| Test de la suite base | Contra 1368d9188^ |
|---|---|
| 4 «R5 negativo: aunque reaparezca un guion con el nombre del libro retirado…» | **falla** |
| 1-3 y 5-10 | pasan |

Solo el test 4 discrimina el arreglo. Los otros 9 caracterizan un comportamiento que ya
existía: sin el guion, PREPARED ya daba INDETERMINATE, como dice el commit.

## Resultado

| Mutante | Qué rompe | Suite base | Base + nueva |
|---|---|---|---|
| M01 | reinstaurar `abandon()` del libro retirado (código del padre) | muere (4) | muere |
| M02 | invocar el libro e ignorar su resultado (solo efecto lateral) | muere (4) | muere |
| M03 | `abandon()` se traga la excepción del `run` y da éxito | muere (4) | muere |
| M04 | `classify` se traga cualquier excepción como REJECTED | muere (10) | muere |
| M05 | rc 127 (fallo al lanzar) cuenta como éxito | muere (4) | muere |
| M06 | PREPARED devuelve REJECTED sin transición | muere | muere |
| M07 | el caso general devuelve REJECTED (fail-open) | muere | muere |
| M08 | estado ausente o nulo cuenta como REJECTED | muere (10) | muere |
| M09 | PREPARED reversible cuenta como REJECTED | muere | muere |
| M10 | invertir `st == "ABANDONED"` | muere | muere |
| M11 | `abandon()` invierte `rc == 0` | muere (4) | muere |
| M12 | invertir el modo tras la transición (RUNNING → REJECTED) | muere (4) | muere |
| M13 | ABANDONED devuelve INDETERMINATE | muere (3) | muere |
| M14 | ABANDONED o PREPARED → REJECTED | muere | muere |
| M15 | `abandon()` sin el chequeo de existencia del guion | muere (4) | muere |
| M16 | sin el chequeo de existencia, y sin guion = éxito | muere | muere |
| M17 | ABANDONED sin distinguir mayúsculas (`"abandoned"`) | **sobrevive** | muere |
| M18 | ABANDONED por subcadena (`"NOT_ABANDONED"`, `["ABANDONED"]`) | **sobrevive** | muere |
| M19 | ABANDONED con espacios recortados (`" ABANDONED "`) | **sobrevive** | muere |

Puntuación: antes 16/19 (84 %); después 19/19 (100 %). Ningún mutante equivalente: M17-M19
pasan a REJECTED («el efecto no ocurrió») estados que no son el ABANDONED exacto del ledger,
y eso deja resoluble un ámbito con un efecto que puede haber ocurrido (L10, fail-open).

El cambio del docstring del módulo no tiene comportamiento; no se muta.

Fragilidad que sigue presente: con la suite base, M01-M03, M05, M11, M12 y M15 los mataba solo
el test 4, y solo por su marca `.llamado`. El test 6 de la suite nueva (guion retirado
presente y saliendo con 1, efecto irreversible) les da un segundo asesino. M08 lo sigue
matando solo el test 10 de la base.

## TDD (rojo contra mutante)

Cada test nuevo falla contra su superviviente (salida de `bats` sobre la copia mutada):

```
M17  not ok 1 M17 invalid: 'abandoned' en minúsculas no es ABANDONED y queda INDETERMINATE
M18  not ok 2 M18: un estado que solo contiene ABANDONED (NOT_ABANDONED) queda INDETERMINATE
     not ok 3 M18 invalid: una lista con ABANDONED como estado no es el estado ABANDONED
     not ok 4 M19 boundary: ' ABANDONED ' con espacios no se normaliza y queda INDETERMINATE
M19  not ok 4 M19 boundary: ' ABANDONED ' con espacios no se normaliza y queda INDETERMINATE
```

Los tests 5 y 6 de la suite nueva refuerzan, no rescatan: el 5 mata M06, M09, M13, M14 y M16;
el 6 mata M01-M03, M05, M06, M11, M12, M14-M16.

Los tests 7-9 cubren bordes de la misma comparación y cada uno mata un mutante propio
(M20-M22, fuera de la tabla porque no sobrevivían a la suite de origen):

```
M20 st.startswith("ABANDONED")         not ok 8 M18 boundary: ABANDONED con sufijo (ABANDONED_OK)...
M21 st in "ABANDONED" (subcadena)       not ok 7 M18 empty: un estado de cadena vacía...
M22 st == "ABANDONED" or st == 0       not ok 9 R5 zero: un estado numérico 0...
```

El test 5 comprueba el diario parseando el JSON (`op`, `scopes[].indeterminate/resolved`), no
con un patrón sobre el texto serializado: un cambio inocuo de separadores en `json.dumps` ya no
lo pone en rojo, y M14 lo sigue matando. Contra `origin/main` las 19 pruebas de las dos suites
pasan.

## Defectos

Ninguno en producción: `classify()` compara el estado exacto y no invoca el guion retirado.
Los supervivientes eran huecos de la suite, no del código. Sin cambio de código de producción;
el fragmento `CHANGELOG.d/mut-1664-control.md` recoge los tests (lo exige PR Guardian, Gate 8).
