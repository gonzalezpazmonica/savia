# Supervivientes de la auditoría de mutación 2b, cerrados (2026-11-29)

> Cierre de los supervivientes de `20261127-barridos-b.md` (rama `agent/test-20261127-mutacion2b`):
> 12 reales y 2 casi equivalentes. Incluye además el P2-2 de la revisión de #1673 (límites del
> bucle nocturno evaluados como aritmética). El código auditado entonces era el de las ramas;
> ahora está en main por #1673, así que cada mutante se volvió a localizar en main
> (`7a66d1a37`; ninguno de los ficheros afectados cambió desde la base de esta rama, `4369b265d`).

## Método

- Dos copias fuera del worktree, en `~/.cache/quema-tmp/mut2b-supervivientes/`: `antes`
  (`git archive origin/main`) y `despues` (`git archive` de esta rama con los tests nuevos).
- Arnés `arnes-mutacion`: reemplazo literal único por mutante (falla si no aparece exactamente una
  vez), ejecución de la suite del fichero mutado y restauración byte a byte. Un mutante muere si
  falla algún test que en la línea base de la misma copia pasaba.
- Python se ejecuta con `PYTHONPYCACHEPREFIX` nuevo en cada ejecución. En la primera pasada A4
  salió muerto por el test de A2: los dos mutantes restan un byte al fichero y se aplicaron en el
  mismo segundo, así que Python reutilizó el `.pyc` del mutante A2. Con la caché aislada, A4 muere
  por su propio test (comprobado también a mano).

## Línea base de las suites afectadas

| Suite | Antes (main) | Después (rama) |
|---|---|---|
| `tests/test-se498-ac10-overnight-description-injection.bats` | 9 ok | 11 ok |
| `tests/python/test_zeroclaw_wifi_server_bind.py` | 4 ok | 7 ok |
| `tests/test-se442-alertas-medias.bats` | 17 ok | 22 ok |
| `tests/test-corporate-adopt-argv.bats` | 6 ok | 8 ok |
| `tests/test-cross-turn-track-session.bats` | 3 ok | 4 ok |
| `tests/test-vaults-cli-containment.bats` | 9 ok | 10 ok |
| `tests/test-overnight-loop-uint-env.bats` (P2-2, nuevo) | 1 ok / 8 fallan | 9 ok |
| `tests/test-overnight-sprint.bats`, `test-se226-overnight-sprint-loop.bats` | 17 + 13 ok | 17 + 13 ok |

Ningún test falla en ninguna de las dos copias sin mutar.

## Tabla mutante → test

| Id | Mutante (en main) | Antes | Después | Test que lo mata |
|---|---|---|---|---|
| A2 | `diff \|= ord(a) ^ ord(b)` → `diff =` | sobrevive | **muere** | `test_token_del_mismo_largo_con_un_caracter_distinto`: mismo largo que `TOKEN`, un carácter distinto en primera, media y última posición, y `q…q`+último carácter igual → `unauthorized` |
| A4 | `MIN_TOKEN_LEN = 16` → `6` | sobrevive | **muere** | `test_limite_de_longitud_del_token`: 15 → `ValueError`, 16 arranca |
| A7 (casi eq.) | `if not ln: break` → `continue` | sobrevive | **muere** | `test_cabecera_en_el_cuerpo_no_cuenta`: token bueno en cabecera y otro en el cuerpo → autorizada; token solo en el cuerpo → `unauthorized` |
| A10 | formato del hash `^[0-9a-f]{64}$` → `^[0-9a-fA-F]+$` | sobrevive | **muere** | `A10`: `abc`, 63, 65 hex y 64 mayúsculas → status 2 y el `curl` simulado no se invoca |
| A11 | comprobación `VAR=valor` → `true \|\|` | sobrevive | **muere** | `A11`: argumento `touch X` → status 2, `X` no existe, sin descarga |
| A12 | `rc=$?` → `rc=0` | sobrevive | **muere** | `A12`: instalador verificado `exit 7` → status 7 |
| A14 | `[ "${PIPESTATUS[0]}" -eq 0 ]` → `true` | sobrevive | **muere** | `A14`: instalador que falla → `WARN Instalación de Ollama fallida`, nunca «instalado (instalador verificado)» |
| A15 | `\|\| { …fallida; exit 1; }` → `\|\| true` | sobrevive | **muere** | `A15`: `emergency-setup.sh` sale con 1, dice «fallida» y no llega al paso 3 |
| B10 | `+ re.escape(ambito)` → `+ ambito` | sobrevive | **muere** | `adopt (B10)`: ámbitos `.*`, `otra\|calidad`, `cal.dad` → sin conflicto |
| B11 | `if not ambito: sys.exit()` → `if False:` | sobrevive | **muere** | `adopt (B11)`: entrada sin ámbito → sin conflicto |
| B12 (casi eq.) | validación de `--session` en `main` → `if False:` | sobrevive | **muere** | `session inválida (B12)`: exit 2, `invalid --session`, sin `Traceback` |
| B15 | `if not math.isfinite(w): sys.exit(1)` → `pass` | sobrevive | **muere** | `federate add (B15)`: `inf`, `-inf`, `nan`, `Infinity` → error y config byte a byte igual |
| O2 | se quita el escape de `\r` en `_audit` | sobrevive | **muere** | `AC-10 (O2)`: ningún byte 0x0D en el audit log, `\r` literal presente |
| O7 | `_timeout_bin` sin respaldo `gtimeout` | sobrevive | **muere** | `AC-10 (O7)`: PATH sin `timeout` con `gtimeout` simulado → la tarea corre y recibe 900 s |

**Casi equivalentes.** No lo son: los dos cambian un contrato observable. A7 deja que una línea del
cuerpo pise la cabecera legítima (petición válida rechazada) y que un token solo en el cuerpo
autorice. B12 cambia el código de salida (2 → 1) y sustituye el mensaje de argparse por una traza.
Se matan en vez de justificarse.

**Prueba de los llamadores (A14).** `savia-shield-setup.sh` comprueba `/usr/local/bin/ollama` por
ruta fija; en una máquina con Ollama instalado esa rama nunca se recorre. El test ejecuta una copia
que solo cambia esa ruta y comprueba con `diff` que las líneas del instalador verificado son
idénticas al original; el mutante aplicado al original llega a la copia.

## Puntuación

- Supervivientes de 2b en main: 0/14 muertos antes, 14/14 después.
- Auditoría 2b completa (40 no equivalentes): 26/40 = 65 % antes, 40/40 = 100 % después. Los 26 que
  ya morían se midieron en las ramas el 27-11 y no se han vuelto a medir en main.
- Equivalentes sin cambios: A8, A13 y O12 (`_state_value` sigue sin llamador; retirarlo es decisión
  del dueño del script).

## P2-2 (review-1673): límites del bucle nocturno

`AGENT_TASK_TIMEOUT_MINUTES` entraba sin validar en `$(( TASK_TIMEOUT_MIN * 60 ))`, y
`AGENT_MAX_CONSECUTIVE_FAILURES` y `--max-tasks` en `[[ … -ge … ]]`. Bash evalúa los subíndices en
ambos contextos: `HOME[$(touch X)]` ejecutaba `touch X`.

- Rojo contra main: 8 de 9 fallan (subíndice `$(…)` en las tres entradas, `010`, `-1`, enorme,
  `0`, vacío); el caso positivo pasa.
- Arreglo: `_require_uint` local en `overnight-sprint-loop.sh` (sin biblioteca compartida):
  `^(0|[1-9][0-9]{0,8})$` más mínimo y tope (minutos 1–1440, fallos 1–1000, tareas 0–100000), antes
  de cualquier aritmética. Inválido → `ERROR` que nombra la variable y exit 1; ninguna tarea se lanza.
  Una variable definida pero vacía ya no cae al valor por defecto (`${VAR-def}` en vez de `${VAR:-def}`).
- Verde en la rama: 9/9.
