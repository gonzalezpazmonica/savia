# Mutación sobre main: filtros jq/sed de #1701 y fallo cerrado de #1665

> Fecha: 2026-11-29 · Rama: `agent/test-20261129-mut-1701-filtros` · Base: `origin/main` (c1ee55877)
> Alcance: solo las líneas que cambiaron #1701 (`git show 98e7a217c`) en `scripts/azdevops-queries.sh`,
> `scripts/knowledge-lint.sh`, `scripts/sdd-research-lane.sh` y `scripts/model-capability-resolver.sh`,
> y #1665 (`git show 8268716ea`) en `scripts/knowledge-lint.sh` (carpeta de memoria y fallo cerrado).
> Suite nueva: `tests/test-pr1701-filtros-mutantes.bats` (11 tests). Las suites existentes no se tocan.
> Un defecto real encontrado y arreglado en `knowledge-lint.sh` (sección «Defecto real»).

## Método

Cada mutante se probó en una copia del repo fuera del worktree (`~/.cache/quema-tmp/mut-1701-filtros/repo`),
con un arnés de reemplazo literal único: cambia la línea, pasa las suites del fichero, pasa la suite nueva y
restaura el original. Muere si falla al menos un test.

Suites existentes por fichero:

- `azdevops-queries.sh`: `test-azdevops-queries-jq-injection.bats`, `test-azure-devops-queries.bats`,
  `test-azdevops-queries-migration.bats`, `test-capacity-planning.bats`.
- `knowledge-lint.sh`: `test-knowledge-lint-sed-injection.bats`, `test-knowledge-lint.bats`.
- `sdd-research-lane.sh`: `test-sdd-research-lane-sed-injection.bats`, `bats/test-sdd-research-lane.bats`.
- `model-capability-resolver.sh`: `test-model-capability-resolver-injection.bats`, `structure/test-model-capabilities.bats`.

## Línea base (código de la rama, todo en verde)

| Suite | Tests |
|---|---|
| tests/test-azdevops-queries-jq-injection.bats | 3 |
| tests/test-azure-devops-queries.bats | 16 |
| tests/test-azdevops-queries-migration.bats | 24 |
| tests/test-capacity-planning.bats | 33 |
| tests/test-knowledge-lint-sed-injection.bats | 3 |
| tests/test-knowledge-lint.bats | 19 |
| tests/test-sdd-research-lane-sed-injection.bats | 3 |
| tests/bats/test-sdd-research-lane.bats | 42 |
| tests/test-model-capability-resolver-injection.bats | 3 |
| tests/structure/test-model-capabilities.bats | 22 |
| **tests/test-pr1701-filtros-mutantes.bats (nueva)** | 11 |

## Discriminación de los tests de #1701 y #1665 contra el padre (L15)

Cada fichero de test, en su versión del commit, se ejecutó contra el script del commit y contra el del padre.

| Test | Con el commit | Con el padre | Discrimina |
|---|---|---|---|
| azdevops jq-injection 1 (valor con `$ENV`) | ok | not ok | sí |
| azdevops jq-injection 2 (campo con `$ENV`) | ok | not ok | sí |
| azdevops jq-injection 3 (positivo: valor con espacios) | ok | not ok | sí |
| knowledge-lint sed-injection 1 (`\|e orden`) | ok | not ok | sí |
| knowledge-lint sed-injection 2 (metacaracteres de regex) | ok | not ok | sí |
| knowledge-lint sed-injection 3 (positivo) | ok | ok | **no** (control positivo) |
| sdd-research-lane sed-injection 1 (`\|;e orden`) | ok | not ok | sí |
| sdd-research-lane sed-injection 2 (barras y `&` literales) | ok | not ok | sí |
| sdd-research-lane sed-injection 3 (positivo) | ok | ok | **no** (control positivo) |
| model-resolver injection 1 (`;orden`) | ok | not ok | sí |
| model-resolver injection 2 (`$(orden)`) | ok | not ok | sí |
| model-resolver injection 3 (positivo) | ok | ok | **no** (control positivo) |
| knowledge-lint 4 (carpeta ausente sale con 3) | ok | not ok | sí |
| knowledge-lint 5 (`--summary` sobre carpeta ausente) | ok | not ok | sí |
| knowledge-lint 6 (carpeta vacía existente sale con 0) | ok | ok | **no** |
| knowledge-lint 7 (carpeta derivada del repo) | ok | not ok | sí |
| knowledge-lint 8 (sin MEMORY_DIR ni memoria, falla cerrado) | ok | not ok | sí |
| knowledge-lint 9 (sin ruta de otra máquina) | ok | not ok | sí |

No discriminantes: los tres controles positivos de #1701 y el test 6 de #1665. Es lo esperable: protegen
contra un arreglo que rompa el caso normal, no contra el defecto, y no deben citarse como prueba del arreglo.
El 3 de azdevops sí discrimina: con el filtro interpolado, un valor con espacios rompía el programa jq.

## Mutantes: antes y después

| Id | Fichero | Mutación | Suites existentes | Con la suite nueva | Test que lo mata |
|---|---|---|---|---|---|
| A1 | azdevops-queries | campo y valor vuelven a interpolarse en el filtro | muere (3) | muere | (existente) |
| A2 | azdevops-queries | solo el campo vuelve al filtro | muere (1) | muere | (existente) |
| A3 | azdevops-queries | solo el valor vuelve al filtro | muere (2) | muere | (existente) |
| A4 | azdevops-queries | sin `--arg valor` | muere (3) | muere | (existente) |
| A5 | azdevops-queries | `--arg campo` recibe el valor | muere (1) | muere | (existente, control positivo) |
| A6 | azdevops-queries | `--arg valor` recibe el campo | muere (2) | muere | (existente) |
| A7 | azdevops-queries | filtro entre comillas dobles con el valor dentro | muere (1) | muere | (existente) |
| K1 | knowledge-lint | vuelve el `sed` con la ref en el script | muere (2) | muere | (existente) + nuevo 1 |
| K2 | knowledge-lint | `grep -v` (regex) en vez de `-F` | muere (1) | muere | (existente) |
| K3 | knowledge-lint | sin el ancla `](…)`: borra cualquier línea que contenga la ref | **sobrevive** | muere | 1: borrar `ena.md` no borra `buena.md` |
| K4 | knowledge-lint | `rc < 1`: índice con solo la huérfana tratado como error | **sobrevive** | muere | 2: índice que queda vacío |
| K5 | knowledge-lint | sin validación de cierre: mueve el temporal aunque grep falle | **sobrevive** | muere | 3: grep muere al escribir el temporal |
| K6 | knowledge-lint | sin `continue`: anuncia FIXED tras el fallo | **sobrevive** | muere | 3, 4 |
| K7 | knowledge-lint | condición `rc` invertida | **sobrevive** | muere | 1, 2, 3 |
| K8 | knowledge-lint | `mv` sin comprobar (código de #1701, antes del arreglo) | **sobrevive** | muere | 4: carpeta sin escritura (defecto real) |
| F1 | knowledge-lint | carpeta ausente devuelve 0 | muere (3) | muere | (existente) + nuevo 5 |
| F2 | knowledge-lint | carpeta ausente devuelve 1 | muere (3) | muere | (existente) + nuevo 5 |
| F3 | knowledge-lint | `-e` en vez de `-d`: un fichero cuenta como carpeta | **sobrevive** | muere | 5: MEMORY_DIR que es un fichero sale con 3 |
| F4 | knowledge-lint | condición de carpeta invertida | muere (10) | muere | (existente) |
| F5 | knowledge-lint | slug: solo las barras pasan a `-` | muere (1) | muere | (existente) |
| F6 | knowledge-lint | slug sin `/g` | muere (1) | muere | (existente) |
| F7 | knowledge-lint | ignora `MEMORY_DIR` | muere (6) | muere | (existente) |
| F8 | knowledge-lint | slug conserva `_` y `.` | muere (1) | muere | (existente) |
| S1 | sdd-research-lane | vuelve el `sed` con la fecha interpolada | muere (2) | muere | (existente) |
| S2 | sdd-research-lane | fecha más antigua por `awk -v` (interpreta barras) | muere (1) | muere | (existente) |
| S3 | sdd-research-lane | `index >= 1`: reescribe cualquier línea que contenga el texto | **sobrevive** | muere | 6: claim con «- Última consulta: » dentro |
| S4 | sdd-research-lane | regex `/^- Última consulta: /` en vez de `index == 1` | **sobrevive** | sobrevive | equivalente (ver abajo) |
| S5 | sdd-research-lane | `_append_to_section` vuelve a `awk -v` | muere (1) | muere | (existente) |
| S6 | sdd-research-lane | el claim pierde las barras invertidas | muere (1) | muere | (existente) |
| S7 | sdd-research-lane | `mv` aunque awk falle | **sobrevive** | muere | 7: awk muere, research.md no se trunca |
| R1 | model-capability-resolver | `emit` sin `%q` | muere (2) | muere | (existente) + nuevos 8-11 |
| R2 | model-capability-resolver | rama sin config: modelo con `echo` | **sobrevive** | muere | 9 |
| R3 | model-capability-resolver | rama sin config: id con `echo` | **sobrevive** | muere | 9 |
| R4 | model-capability-resolver | rama principal: modelo con `echo` | muere (2) | muere | (existente) + nuevo 8 |
| R5 | model-capability-resolver | rama principal: proveedor con `echo` | **sobrevive** | muere | 8: proveedor e id hostiles |
| R6 | model-capability-resolver | rama principal: id con `echo` | **sobrevive** | muere | 8 |
| R7 | model-capability-resolver | rama principal: ruta de config con `echo` | **sobrevive** | muere | 10: carpeta con `$(orden)` en el nombre |
| R8 | model-capability-resolver | rama sin config: ruta con `echo` | **sobrevive** | muere | 10 |
| R9 | model-capability-resolver | rama principal: tier con `echo` (valor del YAML) | **sobrevive** | muere | 11: valores hostiles en el YAML |

**Puntuación (sin el equivalente): antes 22/38 (58 %), después 38/38 (100 %).** 0 supervivientes no equivalentes.

Los filtros de azdevops quedaron bien cubiertos por #1701: sus siete mutantes mueren con la suite existente.
Los huecos estaban alrededor de los filtros: el ancla de la ref y el cierre del temporal en knowledge-lint
(K3-K8), el `-d` del fallo cerrado de #1665 (F3), la línea de frescura y el `mv` de sdd-research-lane (S3, S7)
y siete de los `emit` del resolver, que solo se probaban con el modelo como dato hostil (R2, R3, R5-R9).

### Equivalente

**S4.** `index($0, "- Última consulta: ") == 1` y `$0 ~ /^- Última consulta: /` aceptan las mismas líneas:
el patrón no tiene metacaracteres de regex (el guion fuera de corchetes es literal, no hay `.`), la `Ú` son
los mismos bytes en ambos lados y los dos anclan al principio. No hay entrada que los distinga.

## Defecto real: knowledge-lint `--fix` anunciaba FIXED sin haber reescrito MEMORY.md

Con la carpeta de memoria sin escritura, la redirección `> "$index.tmp"` falla y bash devuelve 1, el mismo
código que grep da cuando no queda ninguna línea. El guion lo tomaba por éxito, el `mv` fallaba sin
comprobarse y se escribía «FIXED: Removed orphan entry» con MEMORY.md intacto. Test 4 de la suite nueva en
rojo contra el código de #1701 (commit 17d06e484) y en verde tras el arreglo (7606b295d): el `mv` entra en la
condición; si falla, se registra el error, se borra el temporal y el guion acaba con estado distinto de 0.
K8 es ese código previo como mutante:

```
# código de la rama
ok 4 knowledge-lint: si no se puede reemplazar MEMORY.md, no anuncia FIXED (defecto real)
# mutante K8 (mv sin comprobar)
not ok 4 knowledge-lint: si no se puede reemplazar MEMORY.md, no anuncia FIXED (defecto real)
```

El test se salta con root (los permisos de carpeta no aplican); en CI y en local corre como usuario.

## TDD: cada test nuevo en rojo contra su mutante

La suite nueva pasa 11/11 contra el código real y cada test falla al menos con un mutante (columna
«Test que lo mata»). Salida literal del arnés, ejemplos:

```
F3:  not ok 5 knowledge-lint: MEMORY_DIR que es un fichero y no una carpeta falla cerrado con 3 (F3)
S7:  not ok 7 sdd-research-lane: si awk muere al escribir la frescura, research.md no se trunca (S7)
R9:  not ok 11 model-resolver: valores hostiles en el YAML de capacidades no ejecutan nada (R9)
```

Cobertura test → mutante: 1 (K1, K3, K7), 2 (K4, K7), 3 (K5, K6, K7), 4 (K6, K8), 5 (F1-F4), 6 (S3), 7 (S7),
8 (R1, R4, R5, R6), 9 (R1, R2, R3), 10 (R1, R7, R8), 11 (R1, R9).

Nota L15: en bats, `! orden` en mitad de un test no hace fallar nada; la suite nueva comprueba las negaciones
con `run` + estado o con `[ ]`, y cada test se ha visto en rojo.
