# Auditoría de mutación — PR #1622 (SE-527 cierra huecos H1/H2 de los verificadores de autoridad)

Fecha: 2026-12-01. Objeto: el commit 3bf86b3bc de `origin/main`, con alcance en las líneas que
cambió en `scripts/judge-routing-verify.sh` (H1: rutas `JUDGE_ROUTING_FILE`/`JUDGE_AGENTS_DIR`,
extracción de `agent:` con cualquier orden, sangría y comillas, y existencia del fichero de
agente) y en `tests/se527_retired_refs.py` (H2: despachos multilínea, con comillas, en flujo
YAML y en JSON, y la línea que se informa). Los dos ficheros son idénticos en 3bf86b3bc y en
la base de esta rama (5c0dccea0); ningún commit posterior de `origin/main` los toca.

Suite base: `tests/bats/test-se527-huecos-verificadores.bats` (40 tests, verde en el worktree).
Suite nueva: `tests/bats/test-se527-verificadores-mutantes.bats` (18 tests, verde).

Método: 25 mutantes dirigidos (B = el verificador bash, P = el comprobador Python), cada uno
una sustitución de texto exacta (se exige una única aparición) aplicada en una copia completa
del árbol (`git archive`) bajo `~/.cache/quema-tmp/`. Cada mutante corre en su propia copia
porque el test 40 recorre el árbol real. El código del worktree solo cambió para arreglar el
defecto D (abajo).

## Resultado

| Mutante | Qué rompe | Suite base | Base + nueva |
|---|---|---|---|
| B01 | ignora `JUDGE_AGENTS_DIR` (vuelve a `$ROOT/.opencode/agents`) | muere (14, 17) | muere |
| B02 | ignora `JUDGE_ROUTING_FILE` | muere (13, 14, 16) | muere |
| B03 | quita el ancla `^[[:space:]]*` del `sed` de `agent:` | muere (1-15, 40) | muere |
| B04 | la clave no es exacta: `[[:alnum:]_-]*agent:` (acepta `fallback_agent:`) | **sobrevive** | muere (B04) |
| B05 | no corta el comentario: `([^#]*)` → `(.*)` | **sobrevive** | muere (B05) |
| B06 | no recorta espacios ni `\r` finales | **sobrevive** | muere (B05, B06) |
| B07 | no quita las comillas del nombre | muere (1-12) | muere |
| B08 | no descarta valores vacíos (`grep -v '^$'`) | **sobrevive** | equivalente tras el arreglo |
| B09 | `sort -u` → `sort` | **sobrevive** | equivalente |
| B10 | quita la guarda `!= */*`: `agent: ../x` sale del directorio | **sobrevive** | muere (B10) |
| B11 | `-f` → `-e`: un directorio `x.md` cuenta como agente | **sobrevive** | muere (B11) |
| B12 | la fila colgante suma aviso, no error (deshace SE-527) | muere (2-12, 13) | muere |
| B13 | routing inexistente sale con 0 | muere (16) | muere |
| B14 | sin la guarda de directorio de agentes inexistente | **sobrevive** | muere (B14) |
| B15 | sin la guarda de routing inexistente | **sobrevive** | muere (B15) |
| P01 | `subagent_type` sin cruzar líneas (`[ \t]*`) | muere (20, 34, 38) | muere |
| P02 | `subagent_type` sin frontera tras el nombre | muere (negativos 19-37) | muere |
| P03 | `subagent_type` sin la comilla opcional antes del nombre | **sobrevive** | muere (P03) |
| P04 | línea del final del hallazgo (`m.end()`) en vez del inicio | **sobrevive** | equivalente |
| P05 | línea del hallazgo con −1 | muere (18, 20, 30, 34, 38) | muere |
| P06 | solo el primer hallazgo por fichero (`search` por `finditer`) | muere (38) | muere |
| P07 | `agent:` sin cruzar líneas | **sobrevive** | muere (P07) |
| P08 | `agent:` sin la guarda de prefijo (casa `revisor-agent:`) | **sobrevive** | muere (P08) |
| P09 | `Task(` sin cruzar líneas | **sobrevive** | muere (P09) |
| P10 | no aplica los patrones de línea (tabla, lista, comillas, ruta) | **sobrevive** | muere (P10) |

Puntuación: antes 10/25 (40 %; 10/23 sin contar los dos equivalentes de partida, 43 %);
después 22/25, y 22/22 sin equivalentes (100 %). Ningún mutante CRASHED.

Para el «después» el código es el de esta rama (con el arreglo D). B04 se reaplicó anclado a la
línea del `sed` (B04b) porque el Check 2b nuevo repite el texto mutado; muere por el test B04.

### Equivalentes

- **B09**: con duplicados, el Check 2 repite el mismo veredicto por cada copia; solo cambian
  los recuentos del resumen. Código de salida y filas señaladas, idénticos.
- **P04**: `m.end()` informa la línea del valor en vez de la de la clave. El contrato de H2
  (cabecera de la suite base) admite cualquiera de las dos en un despacho multilínea.
- **B08**: sobre el código de la PR **no** era equivalente: el mutante (que deja de descartar
  valores vacíos) era más estricto que el original y es lo que destapó el defecto D. Tras el
  arreglo, el Check 2b rechaza cualquier `agent:` sin valor en la línea, así que la fila vacía
  ya falla por los dos caminos y B08 solo añade un error repetido.

### Gravedad

Los supervivientes más graves dejan al verificador de autoridad dar PASS en falso: B04 (un juez
sin fila pasa si otra clave termina en `agent:`), B10 y B11 (una fila apunta fuera del
directorio o a un directorio), B14 y B15 (sin entradas, PASS en vacío), y P07, P09 y P10 (el
comprobador deja de ver referencias vivas a agentes retirados).

## Defecto real (D): filas de routing que el verificador no lee

`judge-routing-verify.sh` solo lee `agent:` en la forma `- agent: nombre` de una línea. Una fila
escrita en otra forma YAML válida que apunta a un agente inexistente daba **PASS** (comprobado
con `yaml.safe_load`, que sí lee las cuatro):

```yaml
  - agent:
      fantasma-judge        # D1 valor en la línea siguiente
  - {mode: disabled, agent: fantasma-judge}   # D2 flujo
  - "agent": fantasma-judge                    # D3 clave entre comillas
  - agent: ""                                  # D4 valor vacío
```

Es el mismo tipo de hueco que H2 cerró en el comprobador Python, en el otro verificador. El
arreglo no cambia ningún comportamiento acordado en la spec: añade el Check 2b, que rechaza como
`UNPARSED ROW` (error, fail-closed) toda clave `agent` que no esté en la forma canónica, en vez
de ignorarla. Comentarios y texto `agent:` dentro de un `rationale` no cuentan (test «D
negativo»). `config/judge-routing.yaml` real pasa, también con `--strict`, y las suites
`test-se527-huecos-verificadores.bats`, `test-se273-s1-judge-routing.bats` y
`test-se527-s1-retire-unused.bats` siguen en verde (81 tests).

Tres mutantes del propio arreglo (fuera de la tabla) mueren con la suite nueva: F01 (el Check 2b
suma aviso, no error) por D1-D4; F02 (sin la alternativa de flujo) por D2; F03 (forma canónica
con valor vacío admitido) por B05, D1 y D4.

## TDD (rojo contra mutante y contra el código de la PR)

Tests B y P de la suite nueva contra cada superviviente, sobre el código de la PR
(`bats -f '^[BP]'`):

```
B04  not ok 1  B04 fail-open: una clave que solo termina en agent no cuenta como fila del juez
B05  not ok 3  B05 comentario: agent: nombre # comentario lee solo el nombre
B06  not ok 3  B05 comentario: ... / not ok 4 B06 borde: espacios y retorno de carro finales ...
B10  not ok 5  B10 fail-closed: un nombre con ../ no sale del directorio de agentes
B11  not ok 6  B11 borde: un directorio llamado nombre.md no es un fichero de agente
B14  not ok 7  B14 fail-closed: directorio de agentes inexistente con routing vacío no pasa
B15  not ok 8  B15 fail-closed: routing inexistente sin jueces en disco no pasa
P03  not ok 11 P03 comillas: subagent_type con comilla abierta y el nombre seguido de más texto ...
P07  not ok 9  P07 multilínea: agent: con el nombre en la línea siguiente es un hallazgo
P08  not ok 12 P08 negativo: una clave que termina en -agent no es la clave agent
P09  not ok 10 P09 multilínea: Task( con el nombre en la línea siguiente es un hallazgo
P10  not ok 13 P10 línea: fila de tabla, lista YAML, comillas y ruta de agente son hallazgos
```

Tests D contra el código de la PR, sin mutar (rojo), y tras el arreglo (18/18 verde):

```
not ok 9  D1 fail-closed: valor de agent en la línea siguiente no esconde una fila colgante
not ok 10 D2 fail-closed: fila en flujo YAML no esconde una fila colgante
not ok 11 D3 fail-closed: clave agent entre comillas no esconde una fila colgante
not ok 12 D4 fail-closed: agent con cadena vacía no es una fila válida
```

B03 y su test son refuerzo: B03 ya moría con la suite base; el test nuevo fija además que un
`rationale` con el texto `agent:` no se lee como fila.

## Fragilidad que sigue presente

- La extracción de `agent:` sigue siendo por líneas, no un parser YAML. El Check 2b convierte
  en error todo lo que no sabe leer, pero un `rationale` en flujo con `, agent:` dentro de la
  cadena daría un falso UNPARSED ROW (fail-closed, no fail-open).
- El modo `--strict` (Check 4) no lo tocó la PR y no se ha mutado; usa `grep -B1 'mode:
  on-demand'`, que depende del orden de claves que H1 dejó de exigir. Comprobado: una fila
  `- mode: on-demand` / `agent: x-judge` sin `rationale` da PASS con `--strict`. Queda como
  propuesta (leer por fila, como el Check 2b), fuera del alcance de esta auditoría.
