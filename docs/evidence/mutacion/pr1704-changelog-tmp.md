# Auditoría de mutación — PR #1704 (temporales propios del CHANGELOG)

Fecha: 2026-11-30. Objeto: commit d0e86cd13, las líneas que cambió y las funciones que las
contienen: `_resolve_changelog_conflict` y `g4` en `scripts/pr-plan-gates.sh`, y el bloque de
resolución de CHANGELOG de `scripts/resolve-pr-conflicts.sh`.
Clase: ruta fija en `/tmp` y borrado ajeno (dos ejecuciones paralelas se pisaban los temporales).

Suite base: `tests/test-changelog-tmp-race.bats` (7) + `tests/test-resolve-pr-conflicts.bats` (40).
Suite nueva: `tests/test-changelog-tmp-mutantes.bats` (10).

Método: 27 mutantes dirigidos. Cada uno es una sustitución de texto que aparece una sola vez,
aplicada a una copia del repo bajo `~/.cache/quema-tmp/mut-1704-changelog-tmp/` (con `bash -n`
comprobado). Cada copia corre la suite base y la nueva con bats. `scripts/mutation-audit.sh`
no sirve aquí: sus mutadores (aritmética, comparación, negación) no generan esta clase.
El código de producción no se ha tocado.

## Test en rojo contra el padre (d0e86cd13^)

Con los guiones de d0e86cd13^ y los tests de #1704, la suite base falla en 5 tests:

```
not ok 3 G4 en paralelo (30 iteraciones, dos clones): … ajenas=36 marcas=20 sin_propia=16
not ok 4 resolve-pr-conflicts en paralelo (30 iteraciones, dos clones): … ajenas=27 marcas=7 sin_propia=28
not ok 6 fail-closed: si mktemp falla, G4 aborta el merge y no deja marcas en el CHANGELOG
not ok 7 ninguno de los dos guiones usa ya rutas fijas /tmp/_cl_ ni /tmp/changelog-
not ok 45 edge: resolve-pr-conflicts cleans temp files (own mktemp -d dir, removed on EXIT)
```

Con d0e86cd13 pasa entera (47/47). Un detalle: el test 5 («no queda nada en TMPDIR») también
pasa contra el padre, porque el padre escribía en `/tmp` y no en `TMPDIR`. Ese test por sí solo
no discrimina el arreglo; quienes lo discriminan son los tests 3, 4 y 7.

## Resultado

| Mutante | Qué rompe | Base | Base + nueva | Test nuevo que lo mata |
|---|---|---|---|---|
| G01 | ruta fija compartida `${TMPDIR}/_cl` | muere | muere | 1, 5 |
| G02 | `mktemp -u -d` + `mkdir -p` (nombre sin reservar) | muere | muere | 5, 9 |
| G03 | plantilla propia sin X (mktemp siempre falla) | muere | muere | 1, 3, 8, 9 |
| G04 | sin trap de limpieza | muere | muere | 1, 3 |
| G05 | limpieza con glob `${TMPDIR}/tmp.*` (borra temporales ajenos) | **sobrevive** | muere | 1 |
| G06 | `rm -rf -- $tmpd` sin comillas | **sobrevive** | muere | 3 |
| G07 | trap RETURN sin `trap - RETURN` | muere | muere | 1, 3, 8, 9 |
| G08 | no comprueba el fallo de mktemp | muere | muere | 5 |
| G09 | el fallo de mktemp devuelve 0 | muere | muere | 5 |
| G10 | el fallo de mktemp no imprime `FAIL:` | muere | muere | 5 |
| G11 | g4 ignora el rc del resolvedor | muere | muere | 5 |
| G12 | g4 no hace `git merge --abort` si el resolvedor falla | **sobrevive** | muere | 5 |
| G13 | limpia antes de usar (antes de `git show`) | muere | muere | 1, 3, 8, 9 |
| G14 | limpia antes del `cp` final | muere | muere | 1, 3, 8, 9 |
| G15 | `tmpd` global (sin `local`) | **sobrevive** | muere | 8 |
| R01 | ruta fija compartida `${TMPDIR}/changelog` | muere | muere | 2, 6, 7 |
| R02 | `mktemp -u -d` + `mkdir -p` | muere | muere | 10 |
| R03 | plantilla propia sin X (mktemp siempre falla) | muere | muere | 2, 4, 10 |
| R04 | sin trap de limpieza | muere | muere | 2, 4 |
| R05 | limpieza con glob `${TMPDIR}/tmp.*` | muere | muere | 2 |
| R06 | `rm -rf -- $tmpd` sin comillas | muere | muere | 4 |
| R07 | no comprueba el fallo de mktemp | **sobrevive** | muere | 7 |
| R08 | fallo de mktemp sin `git merge --abort` | **sobrevive** | muere | 6, 7 |
| R09 | fallo de mktemp sale con 0 | **sobrevive** | muere | 6, 7 |
| R10 | limpia antes de usar | muere | muere | 2, 4, 10 |
| R11 | limpia antes del `cp` final | muere | muere | 2, 4, 10 |
| R12 | trap EXIT → RETURN (fuera de función nunca limpia) | muere | muere | 2, 4 |

Puntuación: base 20/27 (74 %); base + nueva 27/27 (100 %). Ningún mutante equivalente.

En la suite base, R02, R05 y R06 solo mueren por el test 45, que busca el literal
`trap 'rm -rf -- "$tmpd"' EXIT` con grep. Esto es L8 (detector textual). La suite nueva los mata
por comportamiento (tests 10, 2 y 4).

G15 solo sería equivalente con el llamador actual. `gate` ejecuta g4 dentro de `$(...)`, así que
la variable filtrada no sale de la subshell. Quien cargue `pr-plan-gates.sh` y llame a g4
directamente (como hace el test fail-closed de #1704) vería pisada su variable `tmpd`. Como no es
equivalente por contrato, el test 8 lo mata.

## Tests nuevos

1. G4, dos ejecuciones simultáneas con el mismo TMPDIR propio: un temporal ajeno centinela
   (`tmp.ajeno00001/` con nombre de mktemp y `ajeno.txt` suelto) debe sobrevivir, cada CHANGELOG
   tiene su entrada y ninguna ajena, y no quedan restos.
2. Lo mismo con resolve-pr-conflicts (rc 0 en las dos).
3. y 4. TMPDIR con espacio (`$SB/t mp`): el prefijo partido `$SB/t/` sobrevive y TMPDIR queda vacío.
5. G4 con un mktemp que crea e imprime un directorio pero sale con 1: `FAIL:`, HEAD intacto, sin
   `MERGE_HEAD` y sin marcas.
6. resolve-pr-conflicts con mktemp que falla: exit 3, HEAD intacto, sin `MERGE_HEAD` y sin marcas.
7. Lo mismo con un mktemp que falla pero imprime una ruta válida (manda el rc, no la salida).
8. G4 llamado en la misma shell no pisa la variable `tmpd` del llamador ni deja `trap RETURN`.
9. y 10. Carrera de `mktemp -u`: si el nombre devuelto ya lo ocupa otro proceso, ese directorio
   ajeno sobrevive y el CHANGELOG se resuelve. Alcance: el shim `ocupado` solo cambia de
   comportamiento cuando recibe `-u`. El código real no usa `-u`, así que contra él estos dos
   tests son una ejecución normal. Matan a G02 y R02 (vuelta a `mktemp -u`), pero no prueban la
   robustez del código real frente a una carrera de `-u`: esa carrera no existe en él.
11. Sin `QUEMA_TMP_BASE`, el sandbox vive bajo `BATS_TEST_TMPDIR`: en CI o en otra máquina no
    crea nada bajo el `$HOME` del operador (revisión r1, P2).
12. Los dos guiones conservan `set -uo pipefail` en la cabecera.
13. El propio fichero certifica en `scripts/test-auditor.sh` con total ≥ 80 (gate G6b de
    pr-plan; revisión r1, P1). Hoy: 91.

## TDD (rojo contra mutante)

Salida de `bats tests/test-changelog-tmp-mutantes.bats` en cada copia mutante, para los
supervivientes de la base:

```
G05  not ok 1 G4: dos ejecuciones simultáneas no borran temporales ajenos del TMPDIR y no dejan restos
       `resolved_ok A B' failed
G06  not ok 3 G4: con TMPDIR con espacio, la limpieza no borra el prefijo partido ni deja restos
       `[ "$(cat "$SB/t/dato" 2>/dev/null)" = vivo ]' failed
G12  not ok 5 G4: mktemp que falla aunque imprima una ruta → FAIL, merge abortado, clon intacto
       # A: merge a medias
G15  not ok 8 G4: llamado en la misma shell, no pisa la variable tmpd del llamador ni deja trap RETURN
       `[[ "$output" == *"tmpd=del-llamador"* ]]' failed
R07  not ok 7 resolve-pr-conflicts: mktemp que falla aunque imprima una ruta → exit 3, …
       `[ "$(cat "$SB/A.rc")" = 3 ]' failed
R08  not ok 6, 7 resolve-pr-conflicts: mktemp que falla → exit 3, …   # A: merge a medias
R09  not ok 6, 7 resolve-pr-conflicts: mktemp que falla → exit 3, …
       `[ "$(cat "$SB/A.rc")" = 3 ]' failed
```

Contra el código real: 13/13 verdes. Las tres suites juntas: 60/60 (57 antes de los tests
11-13 de la revisión r1).

Rojo de los tests 11-13 antes de su arreglo: 11 falla con el sandbox por defecto en
`~/.cache/quema-tmp` (`[[ "$SB" == "$BATS_TEST_TMPDIR"/* ]]' failed`); 13 falla con el auditor en
51 y `certified: false` (`[ "$status" -eq 0 ]' failed`); 12 falla en una copia sin
`set -uo pipefail` en cualquiera de los dos guiones.

## Notas

- La suite base mata a G01 y R01 con el test de carrera de 30 iteraciones, que es probabilístico.
  La suite nueva los mata de forma determinista con el fallo de mktemp (5, 6 y 7) y con el
  centinela (1 y 2), porque el centinela se comprueba aunque no haya colisión.
- G05: si la carrera no coincide, `resolved_ok` pasa, pero `sentinels_alive` falla igual, porque
  el glob borra el centinela también en serie.

## Defectos

Ninguno. Los 27 mutantes mueren y el comportamiento de d0e86cd13 cumple todos los casos: con
TMPDIR compartido, con espacio, con fallo de mktemp y con nombre ocupado. No hay cambio de
código ni, por tanto, fragmento en CHANGELOG.d/.
