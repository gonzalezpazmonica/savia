---
status: APPROVED
approved_at: 2026-10-27
approved_by: "operadora, AskUserQuestion 2026-10-27"
priority: P1
developer_type: agent-single
created: 2026-10-23
author: Savia
phase: D
risk: L2
related_specs: [SE-352, SE-445, SE-444, SE-366]
origin: investigación de arquitectura agéntica 2026-09-25 a 2026-10-23 (entradas 34 y 38)
timeline:
  - from: "2026-10-23"
    learned: "2026-10-23"
    value: "PROPOSED"
    source: "spec-lifecycle:auto"
---
# SE-460 — Reactivación revalidada: automatizaciones y memoria con vigencia, procedencia y autoridad

## Problema

Lo que persiste (una tarea programada, una entrada de memoria) puede seguir actuando cuando ya no es
legítimo: la instrucción la plantó un contenido externo, la autorización que la justificaba caducó o
alguien la cambió después de aprobarla. Medido sobre `main` (0dd2ea30b):

- **Automatizaciones.** `ScheduledTask` (`scripts/automations/models.py`, gestionado por
  `scripts/savia-automations.sh`) guarda `instructions`, `skill`, `agent` y fechas, pero no quién la creó ni con qué origen, ni una huella de las
  instrucciones aprobadas, ni caducidad. Hoy el riesgo está latente: `scripts/automations/runner.py`
  aún **no** invoca la skill ni el agente (solo registra, línea 8). El día que se active, cada
  disparo ejecutará lo que diga el fichero en ese momento, sin revalidar nada.
- **Memoria estructurada.** Ya hay procedencia y vigencia: `memory-store.sh save --origin` y
  `--expires` (SE-352), `valid_to` bitemporal, y `recall` excluye caducadas por defecto. Pero el
  filtro de origen es opcional (`--min-origin`), y `scripts/memory-stack-load.sh`, que carga memoria
  en contexto por capas, no filtra ni caducidad ni origen (búsqueda de `expir|origin|valid_to` en el
  script: cero coincidencias).
- **Memoria por ficheros del frontend.** Cada hecho es un fichero con `name`, `description` y `type`.
  No hay campo de vigencia: puede haber autorizaciones temporales registradas así, con la fecha de fin
  solo en la prosa, que se cargarían igual después de esa fecha.

## Valor y evidencia

- Xu et al., «After the Attacker Leaves: Benchmarking Carryover Attacks on LLM Agents», arXiv
  2610.28425 (20-oct-2026, EMNLP 2026): CarryoverBench, 12 escenarios y 101 tareas de ataque en tres
  canales, uno de ellos **tareas programadas** y otro **memoria que reaparece**; en cinco modelos
  frontera los payloads se reactivan sin decaimiento medible durante cinco rondas. Verificado.
- Liu et al., «Governance-State Corruption in Long-Term Memory for LLM Agents», arXiv 2610.30698
  (22-oct-2026): seis proveedores, 2.080 pares; cambiar el estado de validez de lo recuperado altera
  la proyección operativa en el 96,25 % de los pares offline, y aplicar la validez con un oráculo la
  restaura en el 100 %. Verificado. Lección: el contenido puede ser correcto y su uso, ilegítimo.

## Alcance

| Slice | Entrega |
|---|---|
| S1 | `ScheduledTask` añade `origin` (`owner|agent|untrusted`, por defecto `untrusted`), `approved_by`, `valid_until` y `approved_hmac`. `savia-automations.sh approve <id>` sella con HMAC-SHA256 una cadena canónica de **todos** los campos que deciden si se ejecuta y con qué autoridad: `instructions`, `skill`, `agent`, `origin`, `valid_until` y `approved_by`. La clave vive fuera del fichero de la tarea y fuera de lo que edita el agente (`~/.savia/automations/seal.key`, 0600, creada en el primer `approve`; el directorio entra en las rutas protegidas de los guards de escritura y de Bash). Un sha256 sin secreto no vale: quien edita el fichero podría recalcularlo. Editar cualquiera de esos campos invalida el sello. Límite declarado: un proceso con el mismo usuario que lea la clave puede sellar; la defensa es la ruta protegida y la revisión, no criptografía. |
| S2 | Revalidación en cada disparo, antes de ejecutar: huella distinta, caducada, origen `untrusted` o sin aprobación → el run queda `blocked_revalidation` con motivo, no se ejecuta y cuenta como fallo para SE-445. Se aplica a `run`, `execute` y `run-due`. Las comprobaciones de S2 no leen `origin` ni `valid_until` del fichero sin verificar antes el sello: sello inválido o ausente → `blocked_revalidation` motivo `huella`. La regla del origen `untrusted` en S2 es **incondicional** (también en sesión interactiva): una automatización dispara sin nadie mirando, así que la persona que la aprobó es la única garantía. D1 afecta solo a la memoria (S3). |
| S3 | `memory-stack-load.sh` excluye entradas caducadas y, en sesiones autónomas (`SAVIA_AUTONOMOUS_RUN=1` o rama `agent/*`), las de origen `untrusted`; el origen `system` (entradas que escribe el propio workspace) se trata como `owner` y se carga; lo excluido se cuenta en una línea («2 caducadas, 1 sin origen fiable omitidas»). Las entradas **sin campo `origin`** (memoria heredada) se tratan como `untrusted`, el mismo valor por defecto de `memory-store.sh save`, y en autónomo se omiten y se cuentan como «sin origen»; la operadora decide en D3 si se migran. «Autónomo» se evalúa al cargar la memoria al arrancar la sesión, antes de que el agente actúe, con el entorno que fijó quien lanzó la sesión: es un filtro de higiene de contexto, no una barrera contra un agente que ya está ejecutando. |
| S4 | Memoria por ficheros: campo opcional `valid_until` en el frontmatter; el cargador lo respeta y `memory-hygiene.sh` lista los ficheros cuya prosa contiene una fecha de fin sin campo (detección por fecha + «hasta»), sin reescribirlos. |

## Fuera de alcance

- Activar la ejecución real del runner (otra decisión).
- Detectar si una instrucción es maliciosa: aquí se exige procedencia y aprobación, no se juzga el texto.
- Reescribir memorias existentes: S4 solo informa.

## Criterios de aceptación

| AC | Verificación |
|---|---|
| AC1 | pytest: una tarea aprobada y sin cambios pasa la revalidación. |
| AC2 | Negativo: cambiar `instructions` después de aprobar → el disparo queda `blocked_revalidation` con motivo `huella`, y el espía de ejecución no se llama. |
| AC2b | Negativo de sello: editar a mano `origin: untrusted` → `owner`, o `valid_until` a una fecha lejana, o `approved_by`, en una tarea aprobada → `blocked_revalidation` motivo `huella` (fixture con el fichero editado y el sello intacto). Un sello recalculado con sha256 simple, sin la clave, también falla. |
| AC3 | Negativo: `valid_until` en el pasado → `blocked_revalidation` motivo `caducada`. |
| AC4 | Negativo: tarea creada sin `--origin` → `untrusted` → bloqueada aunque esté aprobada, hasta que la operadora la reapruebe como `owner`. |
| AC5 | Negativo: una tarea guardada en el formato antiguo (sin campos nuevos) carga sin error y queda bloqueada, no ejecutable. |
| AC6 | BATS: `memory-stack-load.sh` con un fixture de una entrada caducada y una vigente solo emite la vigente y la línea de omitidas. |
| AC7 | Negativo: con `SAVIA_AUTONOMOUS_RUN=1`, una entrada `untrusted` no aparece; sin la variable, sí (comportamiento interactivo intacto). |
| AC8 | Negativo: en una rama `agent/*` sin la variable, una entrada `untrusted` tampoco aparece (la otra definición de autónomo de S3); en `main` sin variable, sí. |
| AC9b | Una entrada con origen `system` se carga en autónomo (no se confunde con `untrusted`) y la línea de omitidas no la cuenta. |
| AC9 | Negativo: una entrada de memoria sin campo `origin` no aparece en autónomo y suma a «sin origen» en la línea de omitidas; con origen `owner` explícito, sí. |

## Riesgos

- Tareas legítimas bloqueadas tras la migración. Es intencionado (AC5): se reaprueban una vez.
- Falsa seguridad: la huella prueba que nada cambió desde la aprobación, no que lo aprobado sea bueno.
  Se dice en la regla.

## Decisiones de la operadora

- **D1**: ¿excluir la memoria `untrusted` también en sesiones interactivas? (propuesta: no; solo autónomas). No afecta a las automatizaciones (S2 bloquea siempre).
- **D2**: caducidad por defecto de una automatización aprobada (propuesta: 90 días).
- **D3**: entradas heredadas sin `origin` (propuesta: omitirlas en autónomo y migrar a `owner` solo las que la operadora marque con una orden explícita de una vez).

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode v1.14 |
|---|---|---|
| Automatizaciones (S1, S2) | scripts Python, sin frontend | los mismos |
| Carga de memoria (S3, S4) | `memory-stack-load.sh` | el mismo script |

### Verification protocol

- [ ] Tests sin frontend.
- [ ] Sin hooks nuevos.

### Portability classification

- [x] **Sin binding de frontend**: la lógica es Python (`scripts/automations/`, pytest) más un script bash de carga de memoria; ninguno depende del frontend. La etiqueta `PURE_BASH` no es exacta para la parte Python.

## Enmienda propuesta 2026-11-09 (repriorización tras Savia Viva R6)

> Propuesta en la misma PR que SE-513, SE-514 y SE-515. No cambia el estado de esta spec; vale cuando la operadora fusione la PR.

- **Límite a declarar**: el sello HMAC con clave local no separa a la persona del agente (argumento de SE-491 y SE-496). S1–S2 son higiene de vigencia y procedencia, no prueba de aprobación humana. Una aprobación con autoridad pasa por SE-488.
- S2 (revalidar en cada disparo) es el antecedente de la revalidación antes del efecto de SE-515 S4.

## Enmienda 2026-11-28 (aprobada 2026-12-03 por la operadora)

> No cambia el estado de esta spec (APPROVED). La operadora aprobó esta enmienda (AC10–AC12) el 2026-12-03; entra en vigor al fusionarse su PR.

**Motivo de la versión:** decisión humana — 2026-12-03, la operadora, a la pregunta «¿Apruebas las enmiendas de criterios de #1700, con las decisiones de arriba?»: «Aprobar las cuatro» (SE-460 AC10–AC12, SE-473 AC8–AC10, SE-497 AC-1b, AC-2b, AC-3b y AC-9b, y SE-536 salvaguarda de retirada). Origen del contenido (dato nuevo, ya declarado en la versión anterior): (1) la idea de que una fuente revocada no debe reaparecer por una derivada viene de EDOA TC06/TC07 (documento privado de la operadora), que la versión anterior no citaba; (2) medición en main (c2789a179): `scripts/memory-stack-load.sh` L3 sirve la caché SQLite sin filtro de vigencia ni origen. La aprobación consta ahora con su cita literal (arriba).

**Hueco que cubre.** S3 y S4 están sin implementar: hoy `scripts/memory-stack-load.sh` no filtra nada en ninguna ruta (ni la caché ni la búsqueda directa en ficheros). Cuando se implementen, filtrar solo la lectura de la fuente no basta, porque la memoria tiene copias derivadas que se sirven por otro camino. Verificado en main (c2789a179): la capa L3 consulta primero la caché SQLite `~/.savia/memory-cache.db`, que `scripts/memory-cache-rebuild.sh` rellena con los `.md` de la memoria auto, y esa consulta no mira vigencia ni origen; la caché tampoco guarda esos campos. También derivan de la memoria el índice vectorial (`memory-store.sh rebuild-index`), el grafo (`build-graph`) y los resúmenes (`consolidate`, `session-summary`). Filtrar solo la fuente deja abierta la vuelta por la copia.

«Revocada» significa aquí cualquiera de los estados que S3 y S4 excluyen: caducada (`valid_until` vencido en el frontmatter, S4) o, en sesión autónoma, de origen `untrusted` o sin origen (S3). Las entradas sustituidas (`supersedes`, SE-366) no están en S3; incluirlas ampliaría su alcance y queda resuelto en D5 (no se incluyen, de momento).

| AC | Verificación |
|---|---|
| AC10 | BATS con un fixture aislado (`HOME` y `PM_WORKSPACE_ROOT` temporales): un `.md` de memoria auto con un marcador único y `valid_until` en el pasado (S4); `memory-cache-rebuild.sh` lo indexa en la caché; `memory-stack-load.sh L3 <marcador>` → el marcador no aparece. Negativo: con `valid_until` futuro, sí aparece. Discrimina la derivada: con S3 implementado solo en la lectura directa de ficheros y sin filtro en la caché, el test falla porque el marcador vuelve por la caché. |
| AC11 | El mismo caso por las otras derivadas que existan al implementar (índice vectorial, grafo, resumen consolidado): tras revocar la fuente, ninguna búsqueda o carga que use la derivada devuelve el marcador. Cada derivada tiene su caso o se declara en el test que no sirve contexto a la sesión. |
| AC12 | Revocar no exige reconstruir: si la derivada está desfasada respecto a la fuente, se filtra contra la vigencia de la fuente al servir, no solo al reconstruir. Caso: revocar sin `memory-cache-rebuild.sh` → AC10 sigue en verde. |

**DECISION D4 (decidida 2026-12-03 por la operadora: «Fuera, a SE-486»).** `vault_rag` y las cúpulas también sirven copias derivadas (fragmentos indexados), pero esta spec trata memoria y automatizaciones, no cúpulas. Decidido: las cúpulas quedan fuera de SE-460 y el mismo caso se lleva a la spec de admisión de Vaults (SE-486) cuando se apruebe.

**DECISION D5 (decidida 2026-12-03 por la operadora: «No, de momento»).** ¿Cuenta como revocada una entrada sustituida (`supersedes`, SE-366)? A favor: una entrada sustituida que vuelve por la caché es el mismo hueco. En contra: S3 no la excluye hoy y añadirla amplía un slice aprobado. Decidido: no se incluye en AC10–AC12 de momento.

## Evidencia de implementación (S1 y S2, 2026-12-23)

S2 es el consumidor de S1, por eso van juntos. El estado de la spec no cambia.

| AC | Estado | Evidencia |
|---|---|---|
| AC1 | cumplido | `tests/python/test_automations_seal.py::test_ac1_*`; BATS `test-automation-revalidation.bats` «AC1» |
| AC2 | cumplido | `test_ac2_change_after_approval_blocks` (con espía); BATS «AC2» |
| AC2b | cumplido | `test_ac2b_*`, incluido sha256 sin clave |
| AC3 | cumplido | `test_ac3_*`; BATS «AC3» |
| AC4 | cumplido | `test_ac4_*`; BATS «AC4» |
| AC5 | cumplido | `test_ac5_*`; BATS «AC5» |
| AC6–AC9b | pendiente | S3, sin implementar |
| AC10–AC12 | pendiente | S3 y S4, sin implementar |

- Código: `scripts/automations/seal.py` (sello y revalidación), `runner.py::run_with_checks` (camino de `run`, `execute` y `run-due`), `savia-automations.sh approve`.
- El sello cubre además de los campos de S1: `id`, `workspace`, `schedule`, `always_allowed_tools`, `success_checks` (son órdenes de shell) y `max_retries`.
- **Límite del sello:** `enabled`, `next_run` y `last_run` deciden también si y cuándo se ejecuta una tarea y no se sellan (`next_run` se recalcula en cada guardado). Quien edite `tasks.json` puede reactivar o adelantar una tarea ya aprobada.
- `approve` rearma una tarea puntual solo si su historial completo está bloqueado; si ya se ejecutó, no la repite.
- **Ruta protegida de la clave (S1): no está en `main` con este cambio.** Se entrega como parche de guards aparte.
- «Cuenta como fallo para SE-445»: el run bloqueado no es éxito (exit 1 en `run`, ✗ en `history`, sin reintentos). Las automatizaciones no tienen contador de fallos consecutivos.
- `AutomationScheduler` recibe un ejecutor del llamante y no tiene consumidor en producción: solo revalida si ese ejecutor es `run_with_checks`.
- La herramienta de lectura no está restringida sobre la clave: el límite declarado en S1 sigue en pie.
- D2: se aplica la propuesta (90 días).
- La skill `automation-scheduler` aún no describe `approve`: su cambio se entrega como parche aparte.
