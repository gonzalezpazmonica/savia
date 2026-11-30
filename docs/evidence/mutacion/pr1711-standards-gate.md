# Auditoría de mutación — PR #1711 (el gate de estándares usa el escáner de la base, L7)

Fecha: 2026-11-30. Objeto: commit 111975196 en `origin/main`, solo las líneas que cambió en
`scripts/standards-compliance-gate.sh`: la función `check_confid` entera (ruta «fuera de git»,
resolución de la base, temporal, `git show` del escáner de la base, comprobación de `--pr-base)`,
ejecución y veredicto).
Suite base: `tests/test-standards-gate-escaner-base.bats` (8 tests, verde).
Suite nueva: `tests/test-standards-gate-escaner-base-mutantes.bats` (15 tests, verde).

Por qué importa (L7): si un mutante de estas líneas sobrevive, una PR puede volver a rebajar el gate
que la juzga sin que ningún test lo note.

Método: 32 mutantes dirigidos (M01-M32), más los 7 que añadió la revisión r1 (M33-M39) y el que añadió la revisión r2 (M40). Cada uno es una sustitución de texto con una sola aparición en una
copia temporal del gate fuera del repo (M22 son dos sustituciones). Las dos
suites corren contra cada copia con `GATE_SRC=<mutante>`, igual que la suite base enseña el rojo contra
otra versión del gate. Además se pasó `scripts/mutation-audit.sh --mutants 10` como contraste. El
código de producción no se ha tocado: el gate está en las PR abiertas #1706 y #1712.

## TDD contra el padre

`tests/test-standards-gate-escaner-base.bats` contra `111975196^`: 6 de 8 en rojo (1, 2, 3, 6, 7 y 8).
Los 2 en verde son «escáner igual en base y rama, que bloquea/aprueba»: no distinguen base de checkout
y fijan que el comportamiento de siempre no cambia. Eso es lo que debían fijar.

`tests/test-standards-gate-escaner-base-mutantes.bats` contra `111975196^`: 13 de 15 en rojo. Los verdes
son el 12 («fuera de git y en verde, no intenta la ruta de la base»), porque en el padre no existía esa
ruta, y el 14 («fuera de git, solo `--pr`»), porque el padre ya llamaba al escáner con `--pr`.

## Resultado

Mata = la suite falla contra el mutante. «Base» lista los tests de la suite base que lo matan; «Nueva»
los de la suite nueva. Numeración de la suite nueva:

1. el escáner de la base recibe `--pr-base <sha de la base> --repo <raíz>` y `TMPDIR` propio
2. el escáner de la base sale con 2 → FAIL
3. sin origin/main ni `--base` → FAIL cerrado
4. no se puede crear el temporal → FAIL cerrado
5. el temporal se borra tras ejecutar el escáner
6. el temporal se borra si la base no tiene escáner, y el mensaje lo dice
7. el temporal se borra si el escáner de la base no tiene `--pr-base`
8. «--pr-base» citado sin el modo `--pr-base)` no cuenta
9. `--base` que no es un commit (un árbol) → FAIL
10. `--base` desconocida → el mensaje dice «base desconocida»
11. fuera de git, el escáner del árbol que bloquea → FAIL
12. fuera de git y en verde, no intenta además la ruta de la base
13. con `SLDC_GATE_ROOT` y el gate fuera del repo, escanea ROOT con el escáner de la base
14. fuera de git, el escáner del árbol recibe solo `--pr`
15. main avanzó tras la bifurcación → escáner del punto de bifurcación, no de la punta de origin/main

Los tests 3, 4, 6, 7 y 10 afirman además que el gate da una sola línea de resultado
(`una_sola_linea`): una rama de fallo que no corte con `return` añade una segunda.

| Mutante | Qué rompe | Base | Nueva |
|---|---|---|---|
| M01 | lee el escáner del checkout de la PR (`cat $SCRIPT_DIR/…`) en vez de `git show "$base:…"` | 1, 2, 6 | 6 |
| M02 | ejecuta `$SCRIPT_DIR/confidentiality-scan.sh` tras validar la base | 1, 6 | — |
| M03 | base = HEAD (`merge-base HEAD HEAD`) | 1, 2 | 1, 3, 6 |
| M04 | sin merge-base con origin/main → PASS | **sobrevivía** | 3 |
| M05 | sin merge-base → base vacía y sigue (`git show :ruta` lee el índice de la PR) | **sobrevivía** | 3 |
| M06 | `--base` desconocida → PASS | 7 | 9, 10 |
| M07 | la base no tiene escáner → PASS | 2 | 6 |
| M08 | el escáner de la base sin `--pr-base` → PASS | 3 | 7, 8 |
| M09 | no se pudo crear el temporal → PASS | **sobrevivía** | 4 |
| M10 | código del escáner de la base tragado (`\|\| true`) | 1, 4, 6 | 2 |
| M11 | rc 2 (error del escáner) cuenta como PASS (`-ne 1`) | **sobrevivía** | 2 |
| M12 | condición «sin git → escáner del árbol» invertida | 1, 2, 3, 6, 7, 8 | 1-12 |
| M13 | fuera de git: código del escáner tragado (`\|\| true`) | **sobrevivía** | 11 |
| M14 | fuera de git: sin `return`, cae también a la ruta de la base | **sobrevivía** | 12 |
| M15 | ignora `--base` (siempre merge-base) | 6, 7 | 9, 10 |
| M16 | `--pr-base HEAD` en vez de la base | **sobrevivía** | 1 |
| M17 | modo `--pr` en vez de `--pr-base <base>` | **sobrevivía** | 1 |
| M18 | sin `--repo "$ROOT"`, o `--repo` con otra raíz (`$SCRIPT_DIR/..`, R09) | **sobrevivía** | 1 (sin `--repo`), 13 (otra raíz) |
| M19 | `git show` sin comprobar: temporal vacío si la base no tiene escáner | **sobrevivía** | 6 |
| M20 | sin comprobar `--pr-base)` en el escáner de la base | 3 | 7, 8 |
| M21 | patrón laxo `--pr-base` (sin «)») | **sobrevivía** | 8 |
| M22 | sin ninguna de las dos comprobaciones: ejecuta el temporal exista o no | 2, 3 | 6, 7, 8 |
| M23 | no borra el temporal tras ejecutar | **sobrevivía** | 5 |
| M24 | no borra el temporal si la base no tiene escáner | **sobrevivía** | 6 |
| M25 | no borra el temporal si falta `--pr-base` | **sobrevivía** | 7 |
| M26 | sin `TMPDIR="$tmp"` para el escáner de la base | **sobrevivía** | 1 |
| M27 | temporal en `/tmp` en vez de `RUNNER_TEMP`/`XDG_CACHE_HOME` | **sobrevivía** | 1, 4, 5, 6, 7 |
| M28 | `rev-parse` sin `^{commit}`: acepta un árbol como base | **sobrevivía** | 9 |
| M29 | `rev-parse` sin `--verify` ni comprobación de fallo | **sobrevivía** | 9, 10 |
| M30 | PASS con rc ≠ 0 en la ruta de la base | 1, 4, 5, 6 | 1, 2, 5 |
| M31 | fuera de git: condición de PASS invertida | 8 | 11, 12 |
| M32 | sin `mkdir -p` de la raíz del temporal | **sobrevivía** | 1, 2, 5, 6, 7, 8 |
| M33 (R30) | comprobación de git sobre `$SCRIPT_DIR` en vez de `$ROOT`: con el gate fuera del repo, ejecuta el escáner del árbol | **sobrevivía** | 13 |
| M34 (R14) | `--base` desconocida: sin `return 0`, sigue con base vacía | **sobrevivía** | 10 |
| M35 (R15) | sin merge-base: sin `return 0`, sigue con base vacía y ejecuta el escáner del índice de la PR | **sobrevivía** | 3 |
| M36 (R16) | temporal no creable: sin `return 0` | **sobrevivía** | 4 |
| M37 (R17) | la base no tiene escáner: sin `return 0` | **sobrevivía** | 6 |
| M38 (R18) | escáner de la base sin `--pr-base)`: sin `return 0` | **sobrevivía** | 7 |
| M39 (R20) | fuera de git: modo `--pr-base` en vez de `--pr` | **sobrevivía** | 14 |
| M40 (X01) | `merge-base origin/main HEAD` → `rev-parse origin/main`: escáner de la punta de main, no del punto de bifurcación | **sobrevivía** | 15 |

Supervivientes de la suite base: 27 de 40. Con las dos suites: 0 de 40.

M33-M39 y la variante R09 de M18 los encontró la revisión r1 con una batería independiente (R01-R31);
los 31 mueren ahora con las dos suites. R09 y M33 solo se ven si `SLDC_GATE_ROOT` apunta a un repo
distinto del que contiene el gate: con el gate dentro del fixture, `ROOT == $SCRIPT_DIR/..` y no se
distinguen. Hoy la CI no fija `SLDC_GATE_ROOT`, pero R09 escanea otro repo y M33 vuelve al escáner del
checkout (L7). M34-M38 no cambian el veredicto (la primera línea sigue siendo FAIL), pero M35 ejecuta el
escáner del índice de la PR. M39 falla cerrado con el escáner real (`--pr-base` sin commit sale 2), pero
dejaba el modo sin fijar.

M40 lo encontró la revisión r2 (X01). En todos los fixtures anteriores `origin/main` era el punto de
bifurcación, así que merge-base y punta coincidían. No es equivalente: si main avanza tras bifurcar la PR
y cambia su escáner, el mutante ejecuta otro escáner y cambia veredicto y SHA del mensaje. No rebaja L7
(la PR tampoco puede tocar la punta de main), pero rompe el contrato «base de merge con origin/main».

Equivalente justificado (r2, X05): `mkdir -p "$tmproot" && tmp=$(mktemp -d …)` → `mkdir -p "$tmproot"; tmp=…`.
Si `mkdir -p` falla, `mktemp -d` en ese mismo directorio también falla y se toma el mismo `FAIL` con
`return 0`. Solo cambia el stderr, que el gate no muestra en su resultado.

Los mutantes que pedía el encargo, por su nombre:

- leer el escáner del checkout: M01 y M02;
- base vacía o ausente como «pasa»: M04, M05, M06 y M07;
- tragar el código de salida: M10 (y M13 fuera de git);
- invertir «sin git → falla»: M12 y M31;
- ignorar `--pr-base`/`--base`: M15, M16 y M17;
- ejecutar el temporal sin comprobar que existe: M19 y M22;
- no borrar el temporal: M23, M24 y M25.

M19 y M29 solo cambian el diagnóstico: el veredicto sigue siendo FAIL, porque la comprobación de
`--pr-base)` (M19) o `git show` (M29) lo para después. No los trato como equivalentes: el mensaje es lo
único que dice a quien lee la CI por qué falló el gate («la base no tiene escáner» frente a «no tiene
modo --pr-base»). Los matan los tests 6 y 10, que fijan el mensaje.

## Contraste con `scripts/mutation-audit.sh`

`mutation-audit.sh --target scripts/standards-compliance-gate.sh --tests
tests/test-standards-gate-escaner-base-mutantes.bats --mutants 10 --json`: 5 ejecutados, 4 matados, 1
superviviente, 5 equivalentes (líneas sin mutador aplicable). Puntuación: 80 %.

- Superviviente: l.103, `return 0` → `return` (mutador return-null). **Equivalente.** Ningún llamante lee
  el código de `check_confid`: `run_check` se captura con `R=$(run_check …)` y el veredicto sale de
  `[[ "$R" != PASS* ]]`, es decir, del texto. Además, `return` sin número devuelve el código del `if/else`
  anterior, que es 0 (un `echo`). Lo mismo vale para cualquier `return N` de la función.

## Defectos

En las líneas de #1711: ninguno. Los 40 mutantes mueren y no hay supervivientes no equivalentes (X05 es equivalente, ver arriba).

Fuera del alcance de la auditoría, pero de la misma clase L7 (**pendiente**, no es un test del bats):
el job «Standards Compliance Gate» (`.github/workflows/ci.yml:719`) ejecuta
`bash scripts/standards-compliance-gate.sh --json` desde el checkout de la PR. #1711 saca de la base el
escáner, pero no el gate. Una PR que reescriba `check_confid` como `echo PASS` pone el job en verde. Test
que lo demuestra (pendiente, para la suite de L7 general que pide la lección: «ningún job obligatorio
ejecuta un `scripts/*` del checkout que la misma PR pueda modificar»):

```bash
@test "L7 (pendiente): el job Standards Compliance Gate no ejecuta el gate del checkout de la PR" {
  run grep -nE '^\s*run: bash scripts/standards-compliance-gate\.sh' .github/workflows/ci.yml
  [ "$status" -ne 0 ]   # hoy sale 0: ci.yml:719
}
```

Hoy el job es `continue-on-error: true` (SE-311, #949). El riesgo se activa cuando pase a obligatorio.
Arreglarlo toca `.github/`, ruta que este encargo no puede tocar.
