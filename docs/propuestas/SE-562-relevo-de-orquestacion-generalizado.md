---
id: SE-562
title: "SE-562 — Relevo de orquestación como capacidad pública: cadenas, relevo, vigía y protocolo nocturno configurables por operador"
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-11
author: Savia
phase: A
risk: L3
human_surface: true
related_specs: [SE-433, SE-498, SE-532, SE-557, SE-561, SE-362]
origin: "Decisión de la operadora, 2026-12-11, por pregunta interactiva: el tooling operativo de orquestación (relevo, cadenas, lanzador, tope de proveedor externo, comprobador de veredictos, vigía de Pulse, plantillas de encargo y protocolo nocturno) hoy solo existe en local, sin historial ni tests versionados, y se generaliza en Savia como capacidad pública, configurable por operador y sin rutas personales."
timeline:
  - from: "2026-12-11"
    learned: "2026-12-11"
    value: "PROPOSED"
    source: "orquestadora, decisión de la operadora 2026-12-11"
---
# SE-562 — Relevo de orquestación como capacidad pública

> **Estado: PROPOSED. No implementada.** Lleva al repo, con tests y configuración por operador, el tooling que hoy mantiene la planta de trabajadores en marcha. No añade capacidad nueva: versiona, parametriza y endurece lo que ya funciona. Una pieza (el fusionador en serie local) se deja fuera a propósito; ver «Fuera de alcance».

## Problema

La planta de orquestación (colas de trabajos, cadenas maker → revisora → arreglo, tope de proveedor externo, vigía de Pulse, protocolo nocturno) lleva semanas sosteniendo el trabajo diario. Vive en un directorio local de estado, sin historial git, sin tests versionados y con la configuración de una sola instalación metida en el código: ruta del repo, nombre del propietario en GitHub, nombres de modelo, horarios, topes del día, ruta de una copia de rescate, identificador de sesión en una ruta de trabajo. Consecuencias medidas al leerlo:

1. **Sin historial ni revisión.** Los cambios del 2026-12-10 (cerrojo de orquestación, validación de campos, marca de propiedad de ramas) se auditaron por lectura de ficheros, no por diff. Un arreglo erróneo no se revierte con `git revert`.
2. **Nadie más puede usarlo.** Otro operador no puede instalar el relevo sin editar rutas en una docena de sitios. «Construir para todo operador» exige perfil activo y adaptadores opcionales, no una máquina como único piloto.
3. **Brechas de seguridad conocidas** que la migración debe cerrar, no copiar (sección «Brechas»).
4. **Mezcla de invariantes y política.** El cerrojo de orquestación y la regla «nunca fusionar sin grant» son invariantes; el tope de 8 trabajadores, la ventana nocturna 23:00-09:00 o el límite de 6 PR al día son política de un operador. Hoy están en el mismo fichero y con el mismo peso.

## Lo que he entendido

> **Pendiente de confirmación.** La spec declara `human_surface: true` porque un operador ve `instalar.sh`, el aviso de escritorio y su fichero de pendientes. Las escenas son una propuesta; no se aprueba la spec hasta que la persona responda a la pregunta interactiva y se copie su respuesta literal.

### Escenas

1. Instalas el relevo en tu máquina por primera vez: ejecutas `instalar.sh` sin opciones y ves, sin que se escriba nada, qué unidades se crearían y en qué rutas.
2. A mitad de la noche una cadena llega al tercer corte por cuota: no se reencola otra vez y en tu fichero de pendientes aparece una línea con el nombre de la cadena y las opciones.
3. Abres el aviso de escritorio por la mañana: dice qué terminó, qué espera una decisión tuya y qué quedó parado, sin siglas internas.
4. Quieres volver a la versión anterior: una sola orden restaura la unidad previa y el estado sigue intacto.

### Palabras de la persona

Pendiente: se citarán literalmente, con fecha, cuando responda.

### Qué SÍ será

- Una instalación que por defecto solo muestra lo que haría, y avisos legibles sin órdenes crípticas.

### Qué NO será

- Ninguna decisión de fusión, aprobación ni cambio de ajustes sin la persona.

### Confirmación

- fecha: pendiente
- respuesta: pendiente (no se inventa ni se resume; la aprobación de la spec espera a la respuesta literal)

## Slice S0 — Prototipo navegable

- prototipo: la salida de `instalar.sh` sin `--aplicar` y el texto del aviso de escritorio y de la línea de pendientes, sobre un estado de ejemplo, antes de escribir ninguna otra lógica.

### Confirmación del prototipo

- Pendiente: la persona lo usa en su dispositivo y su respuesta literal se copia aquí. Ningún slice de código pasa a curso sin ella.

## Inventario de lo local (solo lectura, 2026-12-11)

| Pieza local | Qué hace | Invariantes que aplica |
|---|---|---|
| `quema-relevo.sh` (≈290 líneas, temporizador de 10 min) | Una pasada: reporta fines y latidos a Pulse; reencola cadenas cortadas por cuota (máx. cada 20 min); encola la integradora y la abridora de PR; despierta a la orquestadora sin interfaz; arranca el sprint de fusiones si hay grant vigente; lanza hasta el tope los trabajos de la cola y los del carril externo; avisa si la planta queda sin trabajo | Cerrojo de pasada (`flock`); plazo de apagado; nombres y rutas validados por expresión cerrada con `..` prohibido; campos de cola pasados como argumentos posicionales, nunca interpolados en el guion de `bash -c`; cerrojo de orquestación compartido con la sesión interactiva; el sprint de fusiones solo arranca con grant vigente, una vez por id, bajo su propio cerrojo |
| `quema-cadena.sh` | Ciclo maker → revisora independiente → arreglo → revisora, hasta APPROVE o tope; un `claude -p` distinto por fase | Tope de rondas (2 por defecto); maker ≠ checker, autora y arreglo en el tier medio y revisora en el pesado; worktree propio en rama `agent/*`; marca de propiedad rama+SHA antes de reutilizar una rama local; no revisa dos veces un SHA que ya tuvo HOLD; parche pendiente de hooks detiene la cadena hasta que lo aplique la orquestadora; trazas completas en local con permisos 700 y 14 días |
| `quema-lanzar.sh` | Lanza un trabajador suelto bajo `systemd-run --user` en un worktree propio, en solo lectura si es revisora | Unidad única por nombre; worktree propio |
| `codex-con-tope.sh` | Lanza un encargo del proveedor externo solo si la cuota semanal y la de 5 h están bajo tope | Reserva atómica bajo `flock` (un hueco por trabajo vivo, liberado al terminar); cuota desconocida ≠ 0 (solo un trabajo-sonda en solitario); cada trabajo vivo suma una reserva a la cuota leída; un SALTADO deja marca `done` |
| `fusionar-en-serie.sh` y `.test.sh` | Fusiona PR en serie con squash fijado al SHA validado; 33 casos con `gh` falso (medidos: `Total: 33 PASS, 0 FAIL`) | Veredicto del proveedor externo con nº de PR y SHA de 40 caracteres; el más reciente manda y un HOLD empatado gana; equivalencia solo por diff propio idéntico; STOP del sprint revalidado bajo cerrojo pegado al squash. **Este fusionador no valida grant** |
| `pulse-latido.sh` + `pulse-latido.{service,timer}` | Pasada propia de Pulse cada 10 min sin inferencia: latido, canal de respaldo, guardián del temporizador del relevo, vigía de planta ociosa y de la noche, rotación de trazas | Sin inferencia: solo cuenta y encola; respeta el cerrojo real de orquestación, no el plazo del transcript; planificadora una vez por noche; primer código de salida distinto de cero se propaga a systemd |
| `tareas/quema/{comun,fix-hold,orquestadora-noche,planificar-noche}` | Plantillas de encargo: normas comunes de trabajadores, arreglo tras HOLD, orquestadora nocturna, planificadora | Rutas prohibidas, TDD con test en rojo antes, commits `agent(<tipo>):`, sin información de sesión en repos públicos, marca de fin obligatoria; de noche: nada de fusionar, aprobar ni pasar a Ready, nada de preguntar, una ronda de rediseño por cadena y noche |
| `reserva-noche.md` | Cola de trabajo aprobado para la noche, con formato de línea fijo y tope de clases autorizadas | Cuatro clases de trabajo autorizadas de antemano; cada ítem con encargo ya escrito |
| `quema-relevo.{service,timer}`, `pulse-latido.*` | Unidades `systemd --user` de tipo oneshot con temporizador | — |

## Alcance S0

Seis componentes públicos y un contrato de configuración. Nada se escribe en el repo en tiempo de ejecución.

### P1. Qué vive en el repo

```text
scripts/relevo/
  relevo.sh               # pasada del relevo (lo que hoy es quema-relevo.sh)
  cadena.sh               # ciclo maker → revisora → arreglo
  lanzar.sh               # lanzador de trabajador suelto (unifica con el camino de cadena)
  veredicto-externo.sh    # biblioteca: veredicto con nº de PR + SHA, equivalencia por diff propio
  cuota-externa.sh        # tope y reserva del proveedor externo (opcional)
  vigia.sh                # vigía de planta y noche, invocado por el latido de Pulse
  render.sh               # plantillas → encargos en el estado local
  instalar.sh             # genera/instala unidades; --dry-run por defecto
  config.sh               # lector estricto de la configuración (sin `source`)
  adaptadores/            # opcionales: cuota-codex.sh, notificar-escritorio.sh, copia-rescate.sh
docs/relevo/
  plantillas/*.tmpl       # comun, fix-hold, orquestadora-noche, planificar-noche, revisoras
  reserva-noche.schema.md # formato de ítem, clases autorizadas y sus condiciones
  README.md               # operación, invariantes, reversión
config/relevo/
  relevo.env.example      # todas las claves con su valor por defecto y comentario
  systemd/*.in            # plantillas de unidad con `%h` y marcadores
tests/bats/relevo-*.bats  # S0..S7
```

El fusionador en serie **no** entra en `scripts/relevo/` (ver «Fuera de alcance»); solo su comprobador de veredicto.

### P2. Qué es configuración por operador y qué se queda local

**Configuración** (fichero `${XDG_CONFIG_HOME:-${HOME}/.config}/savia/relevo.env`, local, leído por `config.sh` con lista blanca de claves y sin ejecutar nada; solo se expande `${HOME}`):

| Clave | Por defecto público | Notas |
|---|---|---|
| `RELEVO_REPO` | raíz del checkout desde el que se instala | repo público de trabajo |
| `RELEVO_STATE` | `${HOME}/.savia/relevo` | estado local; el piloto apunta a su directorio actual (ver migración) |
| `RELEVO_WORKTREES` | `${RELEVO_STATE}/worktrees` | un worktree por cadena |
| `RELEVO_SCRATCH` | `${RELEVO_STATE}/scratch` | informes de revisión; nunca una ruta con identificador de sesión |
| `RELEVO_FRONTEND` | `claude` | órdenes del frontend (`claude -p` u `opencode run`) como plantilla con marcadores |
| modelos | resueltos por tier | `heavy`/`mid`/`fast` desde `~/.savia/preferences.yaml` → `tiers.<frontend>`; ningún nombre de modelo en el repo (regla de tiers agnósticos de proveedor) |
| `RELEVO_MAX` | 4 | trabajadores simultáneos; sube cada operador según su cuota |
| `RELEVO_RONDAS` | 2 | rondas de revisión por cadena; tope duro 3 |
| `RELEVO_HASTA` | **obligatorio, sin defecto** | sin fecha de apagado no se lanza nada (ver brechas) |
| `RELEVO_VENTANA_NOCHE` | desactivada | `HH:MM-HH:MM`; sin ella no hay orquestadora nocturna ni planificadora |
| `RELEVO_LEASE_MIN` | 30 | plazo de transcript de la sesión interactiva (complementa al cerrojo) |
| `RELEVO_PULSE_BIN` | `${RELEVO_REPO}/projects/pulse/bin/pulse` | si falta, el relevo funciona y lo anota; Pulse es opcional |
| `RELEVO_EXT_*` | proveedor externo desactivado | `ENABLED`, `CMD`, `MAX` (2), `TOPE` (80), `TOPE_5H` (80), `RESERVA_PCT` (5), `CUOTA_ADAPTADOR` |
| `RELEVO_MERGE_SPRINT` | desactivado | si está activo, el relevo solo llama a `scripts/merge-sprint.sh run` con grant vigente |
| `RELEVO_PR_CADENCIA` | desactivada | módulo opcional «integradora»: máximo por día y horas entre ellas (política propia de cada operador) |
| `RELEVO_GH_OWNER` | derivado de `git remote` | propietario de GitHub; nunca literal |
| `RELEVO_TRAILER` | derivado del perfil/frontend | línea `Co-Authored-By` de los commits de trabajadores |
| `RELEVO_NOTIFY_CMD`, `RELEVO_PENDIENTES` | desactivados | aviso de escritorio y fichero de pendientes de la persona |
| `RELEVO_DRY` | `0` | `1` = ejecución en seco; la opción `relevo.sh --seco` es su sinónimo (un solo mecanismo, ver AC-18) |
| `RELEVO_EJECUTOR` | `systemd` | `systemd` (`systemd --user`) o `proceso` (desacoplado con `setsid`, sin garantía de supervivencia al cierre de la sesión; ver AC-52) |
| `repos.d/<alias>.env` | solo el repo principal | otros repos (alias → ruta, plantilla de revisora) |

**Local, nunca versionado** (directorio de estado y de configuración de cada operador): `runs/` y todos los libros de cadena, colas y marcas (`cola/`, `.intento-*`, `*.rama`, `*.cadena`, `*.done`), trazas stream-json, `orquestacion.lock` y cerrojos de hueco, grants y manifiestos de merge-sprint, STOP, veredictos del proveedor externo (`runs/<proveedor>-*/ultimo.md`), pendientes de la persona, instancia de `reserva-noche.md`, encargos ya renderizados, `relevo.env`, `repos.d/`, nombres y rutas personales y credenciales. El repo contiene solo plantillas y ejemplos con `${HOME}` y variables.

### P3. Invariantes que se conservan como contrato (no son política)

Cada uno lleva su test (ver slices) y no tiene interruptor de configuración:

1. **Cerrojo de orquestación.** Un solo `flock` compartido; la orquestadora sin interfaz lo retiene toda su pasada y no hereda el descriptor en sus procesos hijos; la interactiva lo toma al empezar su turno. El plazo del transcript es complemento, no sustituto.
2. **Tope de rondas y de revisión repetida.** Máximo `RELEVO_RONDAS`; no se revisa dos veces un SHA que ya tuvo HOLD.
3. **Maker ≠ checker.** Fases en procesos distintos; la revisora trabaja sin `Edit` (solo escribe su informe).
4. **Ramas `agent/*`.** Todo trabajo con escritura va en worktree propio de rama `agent/*` derivada de la base; push sin `--force`; una rama local solo se reutiliza con su marca de propiedad y la punta anotada.
5. **Nada de fusiones sin grant.** El relevo no llama a `gh pr merge`, no marca Ready ni aprueba. Solo puede arrancar `scripts/merge-sprint.sh run`, que valida el grant, y solo con grant vigente, una vez por id y bajo el cerrojo de ese script.
6. **Veredicto externo con nº de PR y SHA.** Identidad completa de 40 caracteres; `pr=0` no abre la puerta de fusión; manda el más reciente; un HOLD empatado o abreviado sobre ese SHA bloquea; la equivalencia exige diff propio idéntico.
7. **Protocolo nocturno.** Dentro de la ventana: lo no permitido se deniega, no se espera ni se pregunta; prohibido fusionar, aprobar, Ready, tocar ajustes, permisos o el ejecutor de fusiones, `push --force` y borrar ramas; una sola ronda de rediseño por cadena y noche; solo las clases de trabajo autorizadas en la reserva; lo que necesite decisión va a pendientes de la persona.
8. **Vigía sin inferencia.** Cuenta y encola; nunca decide, nunca fusiona; respeta el cerrojo real; la planificadora corre una vez por noche.
9. **Entrada validada.** Nombres, ramas, bases y rutas por expresión cerrada, sin `..`; ningún campo de cola, informe o plantilla entra en código shell; todo por argumentos posicionales.
10. **Frontera de datos.** Trazas con permisos 700 y 14 días, sin salir de la máquina; ningún contenido de traza, ruta de instalación ni dato de persona se versiona. Proveedor externo opcional y sin dependencia del camino principal.

## Brechas conocidas que la migración cierra (no se copian)

Verificadas leyendo los ficheros locales el 2026-12-11:

- **B1. El lanzador suelto interpola `$P` y `$M` dentro de la cadena de `bash -c`**, mientras que los caminos de cadena, codex y orquestadora ya usan argumentos posicionales. Un nombre de modelo o de ruta con comillas rompe la orden. Se unifica en `lanzar.sh` con posicionales.
- **B2. La rama de un trabajo no se obliga a `agent/*`.** La expresión de validación acepta cualquier rama; el prefijo es convención del encargo. Se exige en `cadena.sh` y `lanzar.sh`.
- **B3. `cadena.sh` no revalida sus argumentos**: depende de que el relevo lo haga. Lanzada a mano o desde otro camino, sustituye `RAMA`, `SHA` y `QUE` con `sed` sobre valores sin comprobar. Se valida en la entrada de cada guion.
- **B4. Apagado con fecha literal en el código** y descripción de unidad desfasada («hasta el lunes 30-11» frente a la fecha del guion). `RELEVO_HASTA` pasa a obligatoria y la unidad no lleva fecha.
- **B5. Reintento por cuota sin contador**: una cadena cortada se reencola cada 20 min sin límite de intentos. `autonomous-safety` fija abortar tras 3 fallos consecutivos. Se añade contador por cadena y estado «necesita a la orquestadora» al tercero.
- **B6. Ruta de informes con identificador de sesión y ruta absoluta de usuario** en `cadena.sh` y en plantillas. Pasa a `RELEVO_SCRATCH`.
- **B7. Defectos de cuota de un solo día como valores por defecto** (8 trabajadores, 8 del proveedor externo, 6 PR al día, «volver a 3 mañana»). Los defectos públicos son conservadores; el piloto los sube en su configuración.
- **B8. El vigía incluye un chequeo de copia de rescate de una persona** (ruta y repo propios). Sale a un adaptador opcional.
- **B9. El fusionador local no valida grant.** No se versiona como ejecutor; ver «Fuera de alcance».

## Slices

Todos en rama `agent/*`; cada slice, un PR pequeño con revisión (tier 3 los que tocan cadena, cerrojo o fusiones; tier 2 el resto). El orden respeta «conectar antes de construir»: cada slice tiene consumidor real (el piloto) antes del siguiente.

### S0 — Esqueleto, configuración y guardia de privacidad (tier 2)

`config.sh`, `relevo.env.example`, `render.sh` mínimo, `docs/relevo/README.md` y el test que escanea `scripts/relevo/`, `docs/relevo/` y `config/relevo/` en busca de rutas absolutas de usuario, nombres de propietario y nombres de modelo.

- **AC-1.** `config.sh` rechaza una clave fuera de la lista blanca, una línea con sustitución de órdenes (`$(`, comillas invertidas) y un valor con salto de línea; cada rechazo cuenta como error y no ejecuta nada.
- **AC-2.** Sin `RELEVO_HASTA`, `relevo.sh` sale con código distinto de cero y no lanza ni encola nada.
- **AC-3.** El escáner de privacidad falla ante `/home/<nombre>`, `/Users/<nombre>`, un propietario de GitHub literal o un identificador de modelo en los ficheros versionados del relevo.
- **AC-4.** `relevo.env.example` documenta todas las claves de la tabla de P2 y un test comprueba que no hay claves usadas en los guiones sin documentar.
- Tests: `relevo-s0-config.bats`, `relevo-s0-privacidad.bats`.

### S1 — Lanzador y cadena (tier 3)

Portar `quema-cadena.sh` y `quema-lanzar.sh` a `cadena.sh` y `lanzar.sh`; cerrar B1, B2, B3 y B6.

- **AC-5.** Cadena de extremo a extremo con frontend simulado: maker → revisora HOLD → arreglo → revisora APPROVE; el libro registra INICIO, HOLD, APPROVE con SHA.
- **AC-6.** Con `RELEVO_RONDAS=2` y dos HOLD, el estado final es `TOPE_RONDAS` y no se lanza una tercera revisión.
- **AC-7.** Un SHA con HOLD previo no se vuelve a revisar: estado `TOPE_RONDAS sin avance`.
- **AC-8.** Rama que no empieza por `agent/`, nombre con `..`, comillas, `|`, `&` o saltos de línea: `cadena.sh` y `lanzar.sh` salen con error antes de crear nada (casos negativos para B1, B2 y B3).
- **AC-9.** Una rama local sin marca de propiedad, o con punta distinta de la anotada, no se reutiliza (`ERROR worktree`).
- **AC-10.** Corte por cuota (salida «hit your limit» solo en el resultado final): estado `LIMITE en <fase>`; la misma frase dentro de un fichero que la revisora lee no cuenta.
- **AC-11.** El parche de hooks pendiente detiene la cadena en `ESPERA_PARCHE` antes de revisar.
- Tests: `relevo-s1-cadena.bats`, `relevo-s1-lanzar.bats`, `relevo-s1-entrada-hostil.bats` (con el frontend sustituido por un guion de prueba que registra su `argv`).

### S2 — Relevo: la pasada (tier 3)

`relevo.sh` con cola, tope, cerrojo de pasada, plazo, reanudación por cuota, integradora y abridora opcionales, arranque del sprint de fusiones y aviso de planta sin trabajo. Cierra B4, B5 y B7.

- **AC-12.** Dos pasadas simultáneas: la segunda sale con «otra pasada en curso» y no lanza nada.
- **AC-13.** Con `RELEVO_MAX=3` y cola de 5, se lanzan 3; el resto queda en cola.
- **AC-14.** Una línea de cola con campos inválidos va a `fallidos/` y no se lanza (cubre nombres, ramas, bases, rutas y `..`).
- **AC-15.** Cadena en `LIMITE`: se reencola como mucho cada 20 min y, tras 3 intentos consecutivos sin avance, pasa a «necesita a la orquestadora» y no se reencola más (B5).
- **AC-16.** Con grant vigente y sin otro sprint, el relevo ejecuta `scripts/merge-sprint.sh run` una sola vez por id; sin grant, grant caducado o `RELEVO_MERGE_SPRINT` desactivado, no hace nada. Un test falla si algún guion de `scripts/relevo/` contiene `gh pr merge`, `gh pr ready` o `gh pr review --approve`.
- **AC-17.** La orquestadora sin interfaz no se encola ni se lanza mientras el cerrojo de orquestación esté tomado, aunque el transcript de la interactiva sea antiguo; y si el turno lo toma la interactiva entre el encolado y el lanzamiento, el trabajo termina con rc 75 sin ejecutarse.
- **AC-18.** `RELEVO_DRY=1` o `relevo.sh --seco`, equivalentes (un solo mecanismo), registran «lanzaría X» sin tocar systemd, Pulse ni la cola.
- **AC-19.** Sin Pulse (`RELEVO_PULSE_BIN` inexistente), la pasada completa funciona y anota la ausencia una vez.
- **AC-51.** Compatibilidad de estado: `relevo.sh --seco` sobre una copia del estado de un operador existente lee cola, `*.cadena`, `*.rama`, `.intento-*` y `*.done` sin reescribirlos; la comparación byte a byte del árbol de estado antes y después da 0 diferencias. Es la garantía de la que dependen M0 y la reversión.
- Tests: `relevo-s2-pasada.bats`, `relevo-s2-cerrojo.bats`, `relevo-s2-merge-sprint.bats`, `relevo-s2-compat.bats`.

### S3 — Plantillas, reserva y protocolo nocturno (tier 3)

`docs/relevo/plantillas/*.tmpl`, `render.sh` completo y `reserva-noche.schema.md`. Las plantillas usan marcadores (`{{REPO}}`, `{{STATE}}`, `{{SCRATCH}}`, `{{TRAILER}}`, `{{NOMBRE}}`, `{{RAMA}}`, `{{INFORME}}`).

- **AC-20.** `render.sh` falla ante un marcador sin valor y ante un valor con `|`, `&`, `\` o salto de línea (cierra la inyección por `sed` de los encargos).
- **AC-21.** La plantilla de orquestadora nocturna contiene, y un test comprueba, las prohibiciones: fusionar, aprobar, Ready, ajustes y permisos, `push --force`, borrar ramas, preguntar.
- **AC-22.** Una reserva con ítem de clase no autorizada o sin encargo escrito se rechaza al encolar; solo se encolan ítems hasta cubrir los huecos libres de `RELEVO_MAX`.
- **AC-23.** Una cadena que ya tuvo su ronda de rediseño esa noche no se reencola; pasa a pendientes con las opciones.
- **AC-24.** Fuera de `RELEVO_VENTANA_NOCHE` no se encola orquestadora nocturna salvo planta ociosa de día con cerrojo libre; sin ventana configurada nunca.
- Tests: `relevo-s3-plantillas.bats`, `relevo-s3-reserva.bats`, `relevo-s3-noche.bats`.

### S4 — Veredicto externo como puerta (tier 4 en lo que toque fusión)

Extraer de `fusionar-en-serie` solo `veredicto_ok` y `equivalencia` a `veredicto-externo.sh` y portar sus casos (identidad de 40 caracteres, más reciente, empate, equivalencia por diff propio, SHA abreviado) a bats con `gh` y repos de prueba. Integrarlo como puerta adicional de `scripts/merge-sprint.sh` es una decisión aparte (ver «Decisiones»).

- **AC-25.** `pr=0`, SHA abreviado, SHA de otra cabeza, o ausencia de informe: la puerta devuelve «no».
- **AC-26.** HOLD más reciente que APPROVE sobre el mismo SHA: «no». APPROVE posterior a HOLD (mismo SHA): «sí». Empate de mtime con un HOLD: «no».
- **AC-27.** Equivalencia: cabeza distinta con diff propio byte a byte idéntico al del SHA aprobado: «sí»; un conflicto resuelto o contexto tocado por main: «no».
- **AC-28.** Mismo resultado con dos operadores de rutas y propietarios distintos (ver «Multioperador»).
- Tests: `relevo-s4-veredicto.bats` (≥ 12 casos, porque el origen tiene 33 casos).

### S5 — Tope y reserva del proveedor externo (tier 2, opcional)

`cuota-externa.sh` y el adaptador de cuota del proveedor; cierra la dependencia de una ruta de sesiones concreta.

- **AC-29.** Con N lanzamientos simultáneos y `RELEVO_EXT_MAX=2`, solo 2 pasan; los demás quedan SALTADO con marca `done`.
- **AC-30.** Cuota desconocida: pasa solo un trabajo-sonda si no hay otro vivo; con otro vivo, SALTADO. Nunca se toma 0.
- **AC-31.** Cuota por encima de `TOPE` o `TOPE_5H` (incluida la reserva de los vivos): SALTADO. Lectura anterior al reinicio de la ventana: cuenta 0 solo para esa ventana.
- **AC-32.** Con `RELEVO_EXT_ENABLED` desactivado, ningún camino del relevo lo invoca y toda la suite pasa sin el proveedor instalado.
- Tests: `relevo-s5-cuota.bats`.

### S6 — Vigía, unidades e instalador (tier 3)

`vigia.sh` invocado por el latido de Pulse, `systemd/*.in` e `instalar.sh`. Cierra B8.

- **AC-33.** Planta ociosa (trabajos vivos + cola por debajo del umbral, y el proveedor externo, si está activo, sin nada) durante 20 min con cerrojo libre: se encola la orquestadora sin interfaz; con cerrojo tomado, no.
- **AC-34.** Temporizador del relevo habilitado y parado: el vigía lo rearranca y lo anota.
- **AC-35.** Reserva vacía dentro de la ventana nocturna: una planificadora por noche, no dos.
- **AC-36.** El vigía no ejecuta ninguna llamada al frontend ni al proveedor externo (test sobre el guion: solo `systemctl`, `pulse`, `find`, `ls`, `pgrep`, `flock`).
- **AC-37.** `instalar.sh` sin `--aplicar` solo imprime las unidades y las rutas; con `--aplicar` escribe únicamente bajo `${XDG_CONFIG_HOME}/systemd/user/`, no pisa una unidad existente sin `--forzar` y deja copia `.pre-relevo`.
- **AC-38.** El adaptador de copia de rescate es opcional: sin él, el vigía no lo menciona.
- Tests: `relevo-s6-vigia.bats`, `relevo-s6-instalador.bats`.

### S7 — Migración del piloto, sombra y corte (tier 3)

Ver «Migración». Criterio de salida de la spec: S7 cerrado con las piezas locales reducidas a envoltorios.

- **AC-39.** El informe de sombra compara, pasada a pasada, las decisiones del relevo local y las de `relevo.sh --seco`; la divergencia debe ser 0 en lanzamientos y reencolados durante ≥ 48 pasadas (8 h) incluida una noche, o cada diferencia está explicada.
- **AC-40.** Tras el corte, un trabajo en marcha antes del corte termina y se reporta a Pulse sin intervención.
- **AC-41.** La reversión (ver más abajo) se ensaya en seco antes del corte y su resultado queda en la evidencia.

## Multioperador («construir para todo operador»)

Suite `relevo-multioperador.bats`, ejecutada en la CI con dos operadores simulados que comparten checkout pero no HOME:

- **AC-42.** Operador A (HOME con espacio en el nombre de usuario, dos repos, proveedor externo activo) y operador B (HOME de otro formato, un repo, sin Pulse, sin proveedor externo, otro frontend de prueba, otra ventana nocturna): `config.sh`, `render.sh` y una pasada completa en seco funcionan en ambos sin editar ningún fichero versionado.
- **AC-43.** Ninguna ejecución de A lee ni escribe fuera de su `RELEVO_STATE`, `RELEVO_WORKTREES` y su configuración; un test con `HOME` de B vacío comprueba que A no deja rastro en él.
- **AC-44.** Dos operadores en la misma máquina (HOME y cuentas distintas) no comparten cerrojo, cola ni marcas de intento.
- **AC-45.** Con el perfil activo sin `preferences.yaml`, los tiers se resuelven a los valores por defecto del frontend y el relevo lo declara; no aborta ni usa un nombre de modelo del repo.
- **AC-46.** La persona piloto es un operador más: su configuración vive en su `relevo.env` local y la suite no contiene ninguno de sus valores.
- **AC-52.** Con `RELEVO_EJECUTOR=proceso`, `relevo.sh` imprime y registra en cada pasada que este ejecutor ofrece sin garantía de supervivencia al cierre de la sesión gráfica (lo lanzado desde la sesión muere con ella) y lanza el trabajo con `setsid` desde el propio guion; con `systemd` no imprime ese aviso. Test: `relevo-multioperador.bats`.
- Sistema de unidades: `systemd --user` es el ejecutor de v1. Un operador sin él ejecuta con `RELEVO_EJECUTOR=proceso` (proceso desacoplado con `setsid`, lanzado por el guion y no desde una sesión de agente; ver AC-52). Un adaptador para `launchd` queda como slice futuro si hay un operador que lo necesite; no se promete en S0.

## Migración desde lo local sin parar la planta

Principio: el estado no se mueve; se cambia el código que lo lee, por piezas, entre pasadas.

1. **M0. Instalar sin activar.** S0-S6 fusionadas. `RELEVO_STATE` del piloto apunta a su directorio de estado actual: la disposición de cola, libros y marcas de la versión pública es **idéntica** a la local y se verifica sin tocarla (AC-51). Nada del piloto se mueve ni se renombra.
2. **M1. Sombra (SE-561).** Un segundo temporizador, solo lectura, ejecuta `relevo.sh --seco` cada pasada y escribe sus decisiones en un registro propio. Un informe compara con el log del relevo local. Caduca a los 7 días; sin promoción automática.
3. **M2. Corte por piezas, de menor a mayor riesgo, siempre entre pasadas** (con el cerrojo de pasada tomado):
   1. vigía y latido (sin inferencia, reversible por completo);
   2. lanzador y cadena: el guion local pasa a un envoltorio de una línea que hace `exec` del público con los mismos argumentos; los trabajos vivos terminan con el código viejo en memoria;
   3. relevo: el `ExecStart` se sustituye con un *drop-in* de systemd (`quema-relevo.service.d/override.conf`), no editando la unidad;
   4. plantillas: el directorio de encargos locales se regenera con `render.sh` y se compara con el actual; las diferencias deben ser solo de rutas.
4. **M3. Estabilidad.** 7 días con el público activo y el local como envoltorios, sin intervención manual; la noche incluida.
5. **M4. Limpieza.** Los originales locales se conservan como `.pre-relevo` durante 14 días y después se retiran. Nada se retira antes de pasar M3.

**Reversión (en cualquier punto antes de M4):** eliminar el *drop-in* y recargar systemd restaura el `ExecStart` local; los envoltorios se sustituyen por los `.pre-relevo`; el estado nunca cambió de forma. Tras M4, la reversión es `git revert` del PR más `instalar.sh --aplicar --forzar` de la versión anterior; el estado sigue compatible (AC-51). Si una pasada pública falla con error, el temporizador local de respaldo (deshabilitado, no borrado) puede habilitarse a mano en 10 s.

## Consumidor

- La planta del piloto (relevo, cadenas, vigía y noche) desde S7; antes, cada slice se prueba contra el piloto en sombra.
- Cualquier operador nuevo que active el relevo con su configuración (AC-42).
- Pulse, que ya consume los eventos de trabajo (`job-start`, `job-beat`, `job-finish`); sin este cambio de contrato.
- El decisor de la cadencia de PR y el informe de coste (SE-557) leen el mismo libro de cadenas.

## Criterios de aceptación globales

- **AC-47.** Ningún fichero versionado de la spec ni de la implementación contiene ruta absoluta de usuario, nombre de persona, propietario de GitHub literal, nombre de modelo ni valor de configuración del piloto (guardia de S0, en CI).
- **AC-48.** `scripts/relevo/` no contiene `gh pr merge`, `gh pr ready`, `gh pr review`, `git push --force` ni `git branch -D`.
- **AC-49.** El relevo funciona con todo lo opcional apagado (sin Pulse, sin proveedor externo, sin ventana nocturna, sin merge-sprint).
- **AC-50.** Cada brecha B1-B9 tiene al menos un test negativo nombrado en su slice.

## Esfuerzo

L en total, repartido en 8 slices de S-M cada uno; S1 y S2 son los mayores (≈90 y ≈290 líneas de lógica con muchas ramas: la cadena tiene 89 y el relevo 289). El grueso del coste son los tests: hoy no hay ninguno versionado salvo los 33 casos del fusionador.

## Riesgos

- **Tocar la planta viva.** Mitigación: sombra primero, corte por piezas con envoltorios, mismo estado, reversión de una orden hasta M4.
- **Fidelidad de la portación.** El código local contiene arreglos de auditoría recientes (cerrojo, marca de propiedad, campos validados). Mitigación: cada arreglo se porta con su test, y el informe de sombra compara decisiones, no solo logs.
- **Dos copias divergentes.** Mientras duren los envoltorios, un arreglo urgente solo se hace en el público. Mitigación: el envoltorio no contiene lógica.
- **Exportar una política como si fuera invariante.** Mitigación: P3 lista los diez invariantes; lo demás es clave configurable con defecto conservador.
- **Revisión.** La spec toca cerrojo de orquestación y camino de fusiones (tier 3-4): revisión de la persona del PR concreto y, para S4, la contra-evaluación de otro proveedor según SE-362.

## Fuera de alcance

- **El fusionador en serie local como ejecutor.** Un fusionador local que no valida grant queda fuera porque contradice la Regla 8 y es un segundo camino de fusión junto a `scripts/merge-sprint.sh` (SE-433). Solo se extrae su comprobador de veredictos y su batería de casos; quien lo mantenga lo mantiene fuera del repo.
- Cambiar `scripts/merge-sprint.sh`, `scripts/risk-tier.py` o cualquier gate de riesgo.
- Nuevo libro de eventos o protocolo: se usan los eventos que Pulse ya acepta.
- Adaptador de `launchd`, ejecución en contenedor o servicio de red.
- Cambiar políticas del operador (tope de 6 PR/día, ventanas, topes de cuota): pasan a configuración con el mismo valor en el piloto, sin decisión nueva.

## Decisiones pendientes de la operadora

1. **S4:** integrar el veredicto externo como puerta adicional de `merge-sprint.sh` (tier 4, núcleo de gobernanza: la fusiona ella), o dejarlo como biblioteca consultiva.
2. **Defectos públicos:** confirmar los valores conservadores de B7 (4 trabajadores, 2 del proveedor externo, topes de cuota 80 %).
3. **Fusionador local:** confirmar que queda fuera del repo.

## Dependencias y relación

- SE-433 (merge-sprint): el relevo solo lo invoca; no lo modifica.
- SE-498 (parada y revocación): el relevo respeta STOP; S2 incluye el caso de STOP presente sin lanzar el sprint.
- SE-532 (catálogo de agentes): el vigía conserva la derivación horaria del catálogo mediante `pulse catalogo`.
- SE-557 (coste por cadena): el aviso de coste del relevo se conserva como módulo opcional que lee el mismo libro.
- SE-561 (modo sombra): la migración M1 es su primer consumidor.
- Regla de tiers agnósticos de proveedor: S0 la hace cumplir con el escáner de modelos.
- SE-505 (puerta de comprensión): la spec tiene superficie humana (instalador, aviso, pendientes); sus escenas y su prototipo están arriba y pendientes de confirmación.
