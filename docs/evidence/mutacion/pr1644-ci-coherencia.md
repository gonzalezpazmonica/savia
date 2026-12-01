# Auditoría de mutación — PR #1644 (validate-ci-local falla cerrado ante BLOCK de coherencia)

Fecha: 2026-12-01. Objeto: `scripts/validate-ci-local.sh` en `origin/main` (5c0dccea0; último
cambio del fichero en c0b46959a), con alcance en:

- `check_coherence()`: las líneas que cambió c468f0ae5 (#1644).
- `report_unverified_gates()` y su llamada, que añadió c0b46959a (#1675, SE-468 AC5), y su
  registro `scripts/lib/unverified-gates.tsv`.

Suites de la PR (línea base, 29 tests en verde): `tests/test-validate-ci-local-coherence.bats`
(17), `tests/test-validate-ci-local-coherence-claude.bats` (7) y
`tests/test-se468-ac5-unverified-gate.bats` (5).
Suite nueva: `tests/test-ci-coherencia-mutantes.bats` (8 tests, verde).

Método: 34 mutantes dirigidos, cada uno una sustitución de texto (con una sola aparición
comprobada) aplicada a una copia del script en un árbol mínimo aislado bajo
`~/.cache/quema-tmp/` con las tres suites, `scripts/lib/{mock-env.sh,unverified-gates.tsv}`,
`scripts/test-auditor-engine.py` y `.github/workflows/evals-ci.yaml`. Las suites de coherencia
copian el script a su propio repo temporal; los tests 4 y 5 de AC5 ejecutan la CLI completa en
el árbol mínimo y comparan códigos de salida entre dos ejecuciones, así que el resto de puertas
falla igual en ambas y no altera la comparación (la línea base pasa 29/29 en ese árbol).
El código de producción no se ha tocado.

## Resultado

| Mutante | Qué rompe | Suites de la PR | PR + nueva |
|---|---|---|---|
| C01 | se quita `\|\| rc=$?`: el código de salida se ignora | muere (7-10, 19-21) | muere |
| C02 | regex solo `^BLOCK` (sin `BLOCK coherence` dentro de línea) | muere (3) | muere |
| C03 | regex solo `BLOCK coherence` (sin `^BLOCK`) | muere (2) | muere |
| C04 | sin ancla: cualquier `BLOCK` bloquea | muere (20, 22) | muere |
| C05 | `-n "$blocks"` → `-z` | muere | muere |
| C06 | límite: `rc -ne 0` → `rc -gt 1` (exit 1 no es error) | muere (10, 20) | muere |
| C07 | `rc -ne 0` → `rc -gt 0` | sobrevive | **equivalente** |
| C08 | la rama de rc ≠ 0 escribe WARN (fallo abierto) | muere | muere |
| C09 | la rama BLOCK escribe WARN (fallo abierto) | muere | muere |
| C10 | WARN se evalúa antes que BLOCK | muere (5, 6, 9, 16, 23) | muere |
| C11 | stderr descartado (`2>/dev/null`) | muere (17) | muere |
| C12 | varios BLOCK sin unir en una línea (sin `paste`) | muere (18) | muere |
| C13 | regex de BLOCK sin distinguir mayúsculas (`grep -iE`) | **sobrevive** | muere (nuevo 1) |
| C14 | el mensaje de rc cita la primera línea, no la última | **sobrevive** | muere (nuevo 2) |
| C15 | sin filtrar líneas en blanco antes de tomar la última | **sobrevive** | muere (nuevo 3) |
| C16 | código fijo 1 en el mensaje | muere (19, 21) | muere |
| C17 | rama de rc ≠ 0 eliminada | muere | muere |
| C18 | detección de advisory con cualquier `WARN` | **sobrevive** | muere (nuevo 4) |
| C19 | rama por defecto → FAIL | muere (13-15, 22) | muere |
| C20 | rc ≠ 0 antes que BLOCK, mensaje de rc sin última línea | muere (20) | muere |
| C21 | rc ≠ 0 antes que BLOCK, mensaje de rc completo | **sobrevive** | muere (nuevo 5) |
| A01 | interruptor `SAVIA_AUTHORITY_REPORT=off` invertido | muere (28) | muere |
| A02 | interruptor off ignorado | muere (28) | muere |
| A03 | registro ausente → `return 1` | sobrevive | **equivalente** |
| A04 | no salta las líneas de comentario del registro | **sobrevive** | muere (nuevo 6, 8) |
| A05 | no salta las líneas vacías del registro | **sobrevive** | muere (nuevo 7) |
| A06 | sin salida temprana: registro sin entradas imprime la cabecera | **sobrevive** | muere (nuevo 8) |
| A07 | columnas cambiadas en el formato (`$spec, $wf`) | muere (28) | muere |
| A08 | override `SAVIA_UNVERIFIED_GATES_FOR_TESTS` ignorado | muere (29) | muere |
| A09 | `read` con IFS por defecto (sin tabulador) | muere (28) | muere |
| A10 | llamada a `report_unverified_gates` quitada | muere (28) | muere |
| A11 | valor por defecto del interruptor a off | muere (28) | muere |
| A12 | TSV sin la entrada de Evals CI Gate | muere (25, 26, 28) | muere |
| A13 | `return 1` al final de `report_unverified_gates` | sobrevive | **equivalente** |

Ningún mutante CRASHED. Los números de test son los de la ejecución conjunta de las tres suites
de la PR (1-17 Codex, 18-24 Claude, 25-29 AC5) y, en la última columna, los de la suite nueva.

Puntuación (equivalentes fuera del denominador): antes 23/31 (74 %); después 31/31 (100 %).

Equivalentes:

- C07: `$?` de una sustitución de órdenes está en 0..255; `-ne 0` y `-gt 0` coinciden en todo
  ese dominio.
- A03 y A13: `report_unverified_gates` se llama como orden suelta, el script corre con
  `set -uo pipefail` (sin `-e`) y el código de salida final sale solo del contador de FAIL.
  Su valor de retorno no es observable.

Por qué los supervivientes no son equivalentes:

- C13: «blocklist actualizada» o «nota: block coherence…» con exit 0 pasan a FAIL: falso
  bloqueo de la CLI por texto informativo.
- C14 y C15: el mensaje de un exit ≠ 0 deja de citar la línea que explica el error (cita la
  primera, o una línea solo de espacios), que es lo que promete el mensaje «última línea».
- C18: «PASS coherence/x: sin WARN pendientes» degrada un PASS a advisory.
- C21: es el formato real de `coherence-gates.sh` (líneas `BLOCK coherence/<puerta>`, resumen
  `-- coherence gates: BLOCK` y exit 1). Con el orden mutado, el FAIL cita solo el resumen y
  pierde los nombres de las puertas bloqueantes; ningún test de la PR combinaba BLOCK
  nombrado con exit ≠ 0 y una última línea distinta de la puerta (el test 4 solo exige FAIL).
- A04-A06: el registro admite comentarios (la cabecera real tiene cuatro) y líneas vacías; sin
  esos saltos el informe lista la cabecera como gates, añade entradas `     (, ): ` o imprime el
  título sin entradas. El test 29 de la PR usa un registro vacío y solo busca «no lo cubre»,
  texto que la cabecera no contiene.

## TDD (rojo contra mutante, verde contra main)

Salida de `bats` de la suite nueva sobre cada copia mutada:

```
C13 not ok 1 C13: 'block' en minúsculas (al inicio o junto a coherence) no bloquea
C14 not ok 2 C14: con exit ≠ 0 el mensaje cita la última línea, no la primera
C15 not ok 3 C15: una última línea solo de espacios no sustituye a la última con texto
C18 not ok 4 C18: la palabra WARN sin 'WARN coherence' no convierte un PASS en advisory
C21 not ok 5 C21: formato real (BLOCK + resumen + exit 1) nombra todas las puertas bloqueantes
A04 not ok 6 A04: las líneas de comentario del registro no se listan como gates
    not ok 8 A06: un registro solo con comentarios no imprime la cabecera del informe
A05 not ok 7 A05: una línea vacía del registro no produce una entrada vacía
A06 not ok 8 A06: un registro solo con comentarios no imprime la cabecera del informe
```

Contra el código real las 8 pasan (`1..8`, todas `ok`), y las 29 de la PR siguen en verde.
Los tests de AC5 nuevos usan el banco rápido de las suites de coherencia con un registro propio
(`SAVIA_UNVERIFIED_GATES_FOR_TESTS`) y el informe activado; no recorren el repo real.

## Defecto real (no arreglado: el fichero está en las PR abiertas #1715, #1718 y #1772)

`report_unverified_gates` pierde en silencio la última entrada del registro si el fichero no
acaba en salto de línea: `read` devuelve 1 en la línea final sin `\n` y el `while` sale sin
procesarla. El registro real hoy sí acaba en `\n`, así que no hay pérdida actual; basta una
edición que quite el salto final para que «Evals CI Gate» desaparezca del informe sin aviso
(cobertura no verificada que deja de declararse). El test 2 de AC5 recorre el registro con el
mismo bucle y tampoco vería esa entrada.

Reproducción (función extraída del script, sin tocar el repo):

```bash
printf '.github/workflows/x.yaml\tGate X\tSE-1\tmotivo x' > sin-salto.tsv
sed -n '/^report_unverified_gates() {/,/^}/p' scripts/validate-ci-local.sh > fn.sh
bash -c 'source ./fn.sh; REPO_ROOT_CI=/nada; SAVIA_UNVERIFIED_GATES_FOR_TESTS=./sin-salto.tsv report_unverified_gates'
# → no imprime nada (rc 0). Con printf '\n' >> sin-salto.tsv imprime la cabecera y «Gate X».
```

Arreglo propuesto (línea 346): `while IFS=$'\t' read -r wf name spec reason || [[ -n "$wf" ]]; do`,
el mismo cambio en el bucle del test 2 de `test-se468-ac5-unverified-gate.bats`, y un test con
un registro sin salto final que exija la entrada en la salida.

Menor, documental: la cabecera de `scripts/lib/unverified-gates.tsv` dice que lo lee
`report_unverified_coverage`; quien lo lee es `report_unverified_gates`.

En `check_coherence` no hay defecto: ningún mutante de fallo abierto sobrevive y los
supervivientes eran huecos de la suite (mensajes, falsos positivos y orden de ramas).
