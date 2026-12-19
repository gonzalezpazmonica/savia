# Auditoría de mutación — PR #1675 (SE-387 §17, informe coherence-closure-status)

Fecha: 2026-12-01. SHA auditado: `c0b46959aacecf191629de58a33ac223a2040f48` (squash de #1675 en
`origin/main`); el código bajo prueba no ha cambiado desde entonces (base de la rama: 5c0dccea0).
Alcance: solo la pieza SE-387 §17 de la PR.

- `scripts/coherence-closure-status.py` (fichero nuevo, 224 líneas).
- `scripts/coherence-gates.sh`: las 4 líneas que emiten `INFO coherence/<gate>: PASS: …`.
- `scripts/coherence-gate-policy.yaml`: las dos evidencias `N/M` reescritas.

Suite base: `tests/test-coherence-closure-status.bats` (13 tests, verde en la rama).
Suite nueva: `tests/test-coherence-closure-mutantes.bats` (22 tests, verde en la rama).

Método: 30 mutantes dirigidos, cada uno una sustitución de texto única (el arnés aborta si el
patrón no aparece exactamente una vez). Cada mutante vive en una copia bajo
`~/.cache/quema-tmp/mut-1675-coherence-closure/m/Mxx/`: `scripts/` y `tests/` son directorios
reales con enlaces al worktree salvo el fichero mutado y las dos suites copiadas, de modo que
`REPO_ROOT` de los tests apunta a la copia (los tests 11 y 13 de la base, que usan el repo real
y `validate-ci-local.sh`, también ejercen el mutante). El control sin mutar (M00) pasa las dos
suites. El worktree no se ha mutado. CRASHED se habría marcado aparte: ningún mutante dejó una
traza de Python en la salida de bats.

No hay comparación contra el padre: el script es nuevo en #1675.

## Resultado

| Mutante | Qué rompe | Suite base | Base + nueva |
|---|---|---|---|
| M01 | regex `LINE` sin ancla `$` (el id del gate se queda en un carácter) | muere (2, 3, 13) | muere |
| M02 | un BLOCK ya no prevalece sobre un WARN previo del mismo gate | **sobrevive** | muere (n1) |
| M03 | invertir `verdicts[gid][0] == "PASS"` (un PASS posterior blanquea un WARN) | **sobrevive** | muere (n2, n3) |
| M04 | WARN antes que BLOCK en el estado de `gates` | muere (7) | muere |
| M05 | `gates_l4_blocking` ignora la graduación L4 de la política | **sobrevive** | muere (n4, n5) |
| M06 | sin gates L4 en la política, `all([])` los da por graduados | **sobrevive** | muere (n5) |
| M07 | matriz constitucional vacía o ausente cuenta como 100 % (0/0) | **sobrevive** | muere (n6) |
| M08 | constitucional con una fila sin COMPLETE cuenta como 100 % (límite −1) | **sobrevive** | muere (n7) |
| M09 | harness: NOT_MEASURED o BLOCK cuentan como cableado | muere (5) | muere |
| M10 | harness: `any` → `all` (un solo DECLARED deja de bajar a DECLARED) | muere (13) | muere |
| M11 | eval L4 sin filas L4 cuenta como cubierta (0/0) | **sobrevive** | muere (n8) |
| M12 | eval L4 con una capability sin cubrir cuenta (límite −1) | **sobrevive** | muere (n9) |
| M13 | `eval_l4_blocking` ignora que la política declare eval-coverage BLOCK | **sobrevive** | muere (n10) |
| M14 | deuda igual al objetivo wave 1 no cumple (`<=` → `<`) | **sobrevive** | muere (n11, n22) |
| M15 | deuda no medida cuenta como 0 y cumple (fail-open) | **sobrevive** | muere (n12) |
| M16 | log de frescura vacío da `OK` en vez de NOT_MEASURED | **sobrevive** | muere (n13) |
| M17 | `FAIL` de frescura no reconocido (`"FAIL"` → `"FAIL:"`) | muere (8) | muere |
| M18 | benchmark con 20 ejecutadas no cumple (`>=` → `>`) | **sobrevive** | muere (n14) |
| M19 | benchmark con 19 ejecutadas cumple (`20` → `19`) | **sobrevive** | muere (n14) |
| M20 | benchmark cuenta READY como ejecutada | muere (2) | muere |
| M21 | sin gate entropy en la política, el criterio se cumple | **sobrevive** | muere (n15) |
| M22 | `"provisional"` en la evidencia ya no cuenta como v0 marcada | **sobrevive** | muere (n16) |
| M23 | deriva de la política invertida (`!=` → `==`) | muere (9, 11) | muere |
| M24 | `--check-policy` sin matriz medida sale 0 (fail-open) | **sobrevive** | muere (n17) |
| M25 | `--check-policy` con deriva sale 0 | **sobrevive** | muere (n18) |
| M26 | sin log de gates, `measured = True` | muere (5) | muere |
| M27 | `coherence-gates.sh`: `grep -E '^PASS:'` sin ancla `^` | **sobrevive** | muere (n19) |
| M28 | `coherence-gates.sh`: `tail -n 1` → `head -n 1` (primera cifra) | **sobrevive** | muere (n20) |
| M29 | `coherence-gates.sh`: INFO vacío para gates que pasan sin cifra | **sobrevive** | muere (n21) |
| M30 | `coherence-gate-policy.yaml`: evidencia constitucional 14/14 → 13/14 | muere (11) | muere |

Los números entre paréntesis son los tests que fallan: sin prefijo, de la suite base; con `n`,
de la suite nueva.

**Puntuación: antes 9/30 (30 %); después 30/30 (100 %).** Ningún mutante equivalente: los 21
supervivientes cambian un criterio de la Definition of Closed (§14), un código de salida de
`--check-policy` o la línea INFO que consume el informe. Doce de ellos (M06, M07, M11, M15,
M16, M21, M24 y los de límite M08, M12, M14, M18, M19) son fail-open: dan por cumplido algo
no medido o incompleto, justo lo que el docstring del script promete evitar.

## Lectura

La suite de la PR prueba un único fixture «feliz» más cuatro desviaciones (sin log, sin
frescura, un BLOCK, un FAIL de frescura). Ningún test miraba los criterios de constitucional,
evals, benchmark ni entropía en su frontera, ni el caso de la matriz vacía, ni los códigos de
salida de `--check-policy` distintos de 0. Las 4 líneas de `coherence-gates.sh` solo se
probaban con una línea `PASS:` por gate.

Fragilidad que sigue presente: M10 lo mata solo el test 13 de la base (pasa por
`validate-ci-local.sh`), y M30 solo el test 11 (repo real). Los dos dependen de piezas ajenas
al script; si esas piezas cambian, ese mutante podría quedar sin asesino. La suite nueva no los
duplica porque los dos ya mueren con aserciones directas.

## Defectos del código

Ninguno. Todos los supervivientes eran huecos de la suite, no fallos del código: el código
real pasa los 22 tests nuevos sin cambios. No se toca `scripts/coherence-closure-status.py` ni
`scripts/coherence-gates.sh`, y por eso no hay fragmento en `CHANGELOG.d/`.

## TDD (rojo contra mutante, verde contra el código real)

Cada test nuevo se ha visto en rojo contra su mutante (salidas TAP en
`~/.cache/quema-tmp/mut-1675-coherence-closure/m/Mxx.mutantes.tap` durante la auditoría).
Muestra:

```
M02  not ok 1 M02: BLOCK tras un WARN del mismo gate prevalece
       `[ "$output" = "BLOCK ['chaos-suite']" ]' failed
M24  not ok 17 M24: --check-policy sin matriz medida sale 2 (fail-closed) con UNVERIFIED
       `[ "$status" -eq 2 ]' failed
M29  not ok 21 M29: un gate que pasa sin cifra no deja línea INFO vacía
       `! grep -qE '^INFO coherence/[^:]+: *$' <<< "$output"' failed
```

Contra el código real: `bats tests/test-coherence-closure-mutantes.bats` → 22/22 ok;
`bats tests/test-coherence-closure-status.bats` → 13/13 ok.
