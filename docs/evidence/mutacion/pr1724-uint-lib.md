# Auditoría de mutación — PR #1724 (biblioteca común de enteros, L1)

Fecha: 2026-11-30. Objeto: commit 51d54eb66 en `origin/main`: `scripts/lib/uint.sh` entero y las
líneas que cambió en `scripts/coherence-court.sh` y `scripts/court-review.sh` (carga de la
biblioteca y `UINT_FAIL_RC`). Además, tres llamadas de muestra (C05, C06, R07) para el caso «el
consumidor ignora el fallo».
Suite base: `tests/test-uint-lib.bats` (26 tests, verde).
Suite nueva: `tests/test-uint-lib-mutantes.bats` (15 tests, verde).

Método: 46 mutantes dirigidos. Cada uno es una sustitución de texto con una sola aparición, aplicada a una
copia mínima del árbol bajo `~/.cache/quema-tmp/` (biblioteca, los dos consumidores, las dos
suites, `git init` para el test de `git grep`). Cada copia corre las dos suites con bats. Además se pasó
`scripts/mutation-audit.sh --mutants 10` sobre la biblioteca como contraste. El código de
producción no se ha tocado.

Valores de ataque (todos rechazados, sin ejecutar nada, por la biblioteca y por los dos
consumidores en cada posición de `score` y en `gate`/`--threshold`): `1+1`, `a[$(touch c)]`, `08`,
`-1`, ` 1`, `1\n2`, cadena vacía (salvo en `coherence-court.sh score`, que la trata como 0 por
contrato `${1:-0}`), 20 dígitos y `HOME[$(touch …)]`.

## TDD contra el padre

`tests/test-uint-lib.bats` contra `51d54eb66^` (copia con la suite nueva de #1724): 24 de 26 en
rojo. Los 2 en verde son «court-review.sh / coherence-court.sh cargan la biblioteca desde su
directorio»: en el padre el validador estaba dentro de cada script con el mismo mensaje y el mismo código, que es
justo el contrato que la PR debía conservar.

## Resultado

Mata = la suite nueva falla contra el mutante (test que lo mata entre paréntesis). «Base» indica
si `tests/test-uint-lib.bats` ya lo mataba.

| Mutante | Qué rompe | Base | Test nuevo que lo mata |
|---|---|---|---|
| M01 | quitar `^` de la regex | muere | 1, 2, 3, 4 (ataque) |
| M02 | quitar `$` de la regex | muere | 1, 2, 3, 4 |
| M03 | aceptar signo `[+-]?` | muere | 2, 3, 4 |
| M04 | aceptar espacios alrededor | muere | 2, 3, 4 |
| M05 | aceptar ceros a la izquierda `^[0-9]{1,6}$` | muere | 1 (`08`), 2, 3, 4 |
| M06 | aceptar vacío `(…)?` | muere | 2, 3 |
| M07 | sin tope de longitud `[0-9]*` | muere | 2 (20 dígitos) |
| M08 | 7 cifras `{0,6}` | muere | — (lo mata la base: «rechaza 7 cifras») |
| M09 | sin comparación con el tope | muere | 12, 14 |
| M10 | frontera `-gt` → `-ge` | muere | 12 |
| M11 | tope sin validar | muere | 5 |
| M12 | tope sin límite de cifras (20 cifras desbordan) | **sobrevive** | 5 |
| M13 | RC sin validar | **sobrevive** | 6 (RC 0), 7 (RC 256) |
| M14 | RC admite 0 | **sobrevive** | 6 |
| M15 | RC sin límite de cifras (`exit 256` = 0) | **sobrevive** | 7 |
| M16 | rama de formato: `exit 0` | muere | 1-4, 6-8, 10, 11, 13, 14 |
| M17 | rama de formato: `return` | muere | 1-4, 6-8, 10, 13, 14 |
| M18 | rama de rango: `return` | muere | 12, 14 |
| M19 | rama de tope: `return` | muere | 5, 14 |
| M20 | rama de rango: `exit 1` | muere | 12, 14 |
| M21 | `UINT_FAIL_RC` heredado del entorno | **sobrevive** | 8 |
| M22 | `UINT_MAX` heredado del entorno | **sobrevive** | 9 |
| M23 | `_UINT_RE` heredada del entorno | **sobrevive** | 10 |
| M24 | tope por defecto 99999 | muere | 11 |
| M25 | tope por defecto 9999999 | muere | 11 |
| M26 | `require_uint` devuelve 0 sin validar | muere | 1-8, 10-14 |
| M27 | `_require_uint` en subshell (el llamante sigue) | muere | 3, 4, 12, 13 |
| M28 | `_require_uint` ignora el tope | **sobrevive** | 12 |
| M29 | `_require_uint` con RC fijo 2 | muere | 4, 13 |
| M30 | `_require_uint … \|\| true` | sobrevive | **equivalente** (ver abajo) |
| M31 | RC por defecto fijo 2 | muere | 4, 13 |
| M32 | se valida una constante, no el valor | muere | 1-4, 6-8, 10-14 |
| M33 | l.27 `>&2` → `>=&2` (de `mutation-audit.sh`) | **sobrevive** | 5 (mensaje de tope inválido) |
| C01 | coherence: fallo de carga ignorado | muere | 15 |
| C02 | coherence: sin `UINT_FAIL_RC=1` | muere | 4 |
| C03 | coherence: biblioteca desde el cwd | muere | — (lo mata la base: test del cwd) |
| C04 | coherence: fallo de carga sale con 0 | muere | 15 |
| C05 | coherence: `( _require_uint C … )` | muere | 4 |
| C06 | coherence: `( _require_uint threshold … )` en `gate` | **sobrevive** | 4 |
| R01 | court-review: fallo de carga ignorado | muere | 15 |
| R02 | court-review: sin `UINT_FAIL_RC=2` | sobrevive | **equivalente** |
| R03 | court-review: `UINT_FAIL_RC=0` | sobrevive | **equivalente** |
| R04 | court-review: `UINT_FAIL_RC=1` | muere | 3 |
| R05 | court-review: biblioteca desde el cwd | muere | — (lo mata la base) |
| R06 | court-review: fallo de carga sale con 0 | muere | 15 |
| R07 | court-review: `( _require_uint H … )` | **sobrevive** | 3 (posición H) |

Numeración de tests nuevos: 1 `08`; 2 ataque sobre la biblioteca; 3 ataque sobre court-review;
4 ataque sobre coherence (score y gate); 5 tope de 20 cifras; 6 RC 0; 7 RC 256; 8-10 entorno
(`UINT_FAIL_RC`, `UINT_MAX`, `_UINT_RE`); 11 tope por defecto en el mensaje; 12 tope de
`_require_uint`; 13 el rechazo corta al llamante; 14 cada rama corta con el RC pedido; 15 sin
biblioteca, código exacto de cada consumidor.

Puntuación: suite base 32/46; base + nueva 43/46, y los 3 restantes son equivalentes:
**0 supervivientes no equivalentes**.

`mutation-audit.sh` (10 mutantes, filtrado a los tests de la biblioteca porque su copia aislada no
lleva los consumidores ni `git`): 2 muertos, 2 vivos y 6 equivalentes (`mutator=none`). Los vivos son la l.27
(es M33, que mata el test 5) y la l.6, que es un comentario y por tanto es equivalente.

## Equivalentes

- **M30** `_require_uint() { require_uint …  || true; }`: `require_uint` no tiene ninguna ruta que
  devuelva distinto de 0. Todos los rechazos hacen `exit`, y el éxito termina en un `if` falso,
  que devuelve 0. El `|| true` no puede ejecutarse.
- **R02** quitar `UINT_FAIL_RC=2` de `court-review.sh`: la biblioteca, que se carga en la línea
  anterior, fija `UINT_FAIL_RC=2` sin condiciones. El valor es el mismo.
- **R03** `UINT_FAIL_RC=0` en `court-review.sh`: `require_uint` normaliza un RC fuera de 1-99 a 2
  (`[[ "$rc" =~ ^[1-9][0-9]?$ ]] || rc=2`), así que sale con 2 igual que el original. La
  equivalencia depende de esa normalización, y M13 y M14, que la quitan, mueren con los tests 6 y 7.

## TDD (rojo contra mutante)

Salida de `bats tests/test-uint-lib-mutantes.bats` contra cada mutante que la base dejaba vivo
(resumida):

```
M12  not ok 5 M12: un tope de 20 cifras es un tope inválido, no un número que desborda
M13  not ok 6 M13/M14: un RC 0 …; not ok 7 M13/M15: un RC 256 (exit 256 = 0) tampoco
M14  not ok 6 M13/M14: un RC 0 en el cuarto argumento no convierte el rechazo en éxito
M15  not ok 7 M13/M15: un RC 256 (exit 256 = 0) tampoco
M21  not ok 8 M21: UINT_FAIL_RC del entorno no cambia el código de salida
M22  not ok 9 M22: UINT_MAX del entorno no cambia el tope por defecto
M23  not ok 10 M23: _UINT_RE del entorno no relaja la regex
M28  not ok 12 M28: _require_uint respeta el tercer argumento como tope
M33  not ok 5 M12: un tope de 20 cifras es un tope inválido, no un número que desborda
C06  not ok 4 ataque: coherence-court.sh score y gate rechazan cada valor con 1
R07  not ok 3 ataque: court-review.sh score rechaza cada valor en cada posición con 2
```

Contra el código real, las dos suites están en verde (41/41).

## Defectos

Ninguno. Todos los mutantes no equivalentes mueren y el comportamiento observado cumple el
contrato de la PR: rechazo con mensaje en stderr, sale con 2 (court-review) o con 1 (coherence), falla cerrado si
falta la biblioteca, y ni el entorno ni el cwd influyen.

## Pendiente

Pieza de autoridad (validación de entrada de gates): TDD cruzado. Esta es la mitad de Claude;
**falta la mitad de Codex**.
