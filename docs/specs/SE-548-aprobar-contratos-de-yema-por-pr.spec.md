---
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-02
author: Savia
phase: A
risk: L4
human_surface: true
related_specs: [SE-488, SE-343, SE-362, SE-501, SE-544]
origin: "Bloqueo de tres trabajos (Y-VI-1, AY-3/C-0009, parte «yema revocar» de D2): aprobar un contrato de Yema exige TTY o ticket de diálogo y la operadora trabaja desde el móvil (CRIT-036). Corrección de la orquestadora 2026-12-02: la versión anterior duplicaba SE-488 (aprobaciones por fusión de PR, IMPLEMENTING, P0) sin citarla. Esta versión es una extensión de SE-488. Código de Yema leído en main 0ab314c. Solo spec."
timeline:
  - from: "2026-12-02"
    learned: "2026-12-02"
    value: "PROPOSED"
    source: "orquestadora; encargo de la quema del 2026-12-02"
---
# SE-548 — Contratos de Yema sobre las aprobaciones por fusión de PR (extensión de SE-488)

> **Qué es y qué no es.** SE-488 ya define cómo la operadora aprueba desde el móvil lo que amplía la autoridad de un agente: fusiona una PR en un repo privado de aprobaciones y el verificador comprueba el commit de merge sin red. Su tipo `yema-contrato` ya existe. **SE-548 no crea otra vía ni otro formato**: reutiliza esa verificación tal cual (No crea un segundo formato de recibo, de libro ni de artefacto) y fija solo lo que es propio de Yema: la huella del contrato, la regla del contrato activo, `puerta.activo()` y el caso C-0009 frente a C-0010. Si algo de esta spec contradice SE-488, **manda SE-488**. Es núcleo de autoridad de Yema: TDD cruzado y una PR que fusiona la operadora (SE-362 tier 4).

## Qué hereda de SE-488 (no se redefine aquí)

- **Artefacto y recibo.** `aprobacion/1`, tipo `yema-contrato`, objeto `{id, huella}` con la huella sha256 completa (R1); el recibo de merge verificable sin red R2.1–R2.9: cadena first-parent hasta el génesis fijado, firma de web-flow con clave fijada, autor de la operadora, una sola entrada `A`, esquema y caducidad ≤ 24 h, suelo monótono, libro de consumidos por `(nonce, unidad)` con la unidad `cid@huella`, tipo habilitado por separado. Lo implementa `scripts/approval-receipt.py` (S1 de SE-488, ya en main) y Yema lo invoca como CLI.
- **Identidades (R3 de SE-488).** La separación entre la identidad que abre la PR y la persona que la fusiona, la App sin permiso de administración y el token personal sin acceso al repo de aprobaciones se resuelven allí, no aquí. `merged_by` de la API es evidencia y no decide (SE-488 R2, final).
- **Lado de Yema (R5 de SE-488).** `_persona_presente` acepta el recibo como tercer camino; `activar` y la transición a un estado de `HUMANAS` lo aceptan; la evidencia anota `via: "github:<sha12>"`; `gobierno/politica.json` gana `aprobacion_github`, y `yema solicitar <id>` y `yema sincronizar` son las órdenes nuevas.
- **Flujo móvil.** Tres toques desde la notificación (R6 de SE-488). La escena para la persona es la de SE-488; aquí no se rediseña.

SE-548 depende de que R5 de SE-488 se implemente en Yema y de que AC-7 de SE-488 (la prueba real con la App) esté documentado y sea favorable. Hoy el lado de Yema no está implementado. SE-548 no lo implementa: añade a esa PR de Yema los requisitos D1–D4 de abajo.

## Problema propio de Yema

1. **Solo un contrato activo.** `contratos/ACTIVO` es un puntero a un único id. `_aprobar` rechaza aprobar `X` si `puerta.activo()` devuelve otro contrato vigente (`yema.py:330-332`). Enmendar el mismo id sí se admite. **C-0010 está activo: aprobar C-0009 exige antes suspender o revocar C-0010, y enmendar C-0010 después de activar C-0009 queda bloqueado por la misma regla.** Aunque la aprobación llegue por fusión, el bloqueo sigue.
2. **Suspender y revocar ya no piden TTY, volver sí.** `suspender` y `revocar` están en `GOBIERNO_LIBRE` y la CLI no les exige TTY (`HUMANAS = {aprobado, activo}`): un agente puede dejar a Yema sin contrato, que es la dirección segura. Lo que nadie hace sin TTY es **volver a tener un contrato vigente**. Esa asimetría es el bloqueo real de «yema revocar» en D2.
3. **Aprobar no es reaprobar.** `_aprobar` solo admite `borrador`, `cuestionado`, `candidato` y `en_revision` (`yema.py:334-336`); desde `activo` responde «no se puede aprobar desde el estado activo».
4. **La huella es lo que ata todo.** `contrato.vigente()` compara `aprobacion.huella` con `huella(c)` en cada decisión (`contrato.py:162-163`). Un recibo solo vale para la huella exacta que lleva.

## Contradicciones con SE-488 y qué se retira

La versión anterior de SE-548 contradecía a SE-488 en los puntos siguientes. Manda SE-488; esta spec los retira.

| Versión anterior de SE-548 | SE-488 | Resolución |
|---|---|---|
| La API de GitHub (`merged_by`, `merged`) decide si hay aprobación | R2: decide el commit de merge firmado por web-flow, con autor de la operadora y una sola entrada `A`; `merged_by` es evidencia (R2.4) | Se retira la verificación por API. Yema invoca el verificador de SE-488 |
| El contrato viaja en una PR del repo público de Yema (`gobierno/contratos/`), con marcadores `{{…}}` para las rutas privadas | La PR vive en un repo **privado** de aprobaciones y solo lleva `{id, huella}`; el contrato no viaja | Se retiran el repo público, los marcadores y la pregunta abierta sobre rutas privadas: el contrato sigue en el estado privado de Yema y no hay nada que parametrizar |
| Bloque `aprobacion_por_pr` en la política | R5: `aprobacion_github` (espejo, autor, clave web-flow, génesis, caducidad, tipos) | Se usa `aprobacion_github`; SE-548 no añade claves a ese bloque |
| Recibo propio `aprobaciones-pr/…` firmado con HMAC, más un recibo de descarte, y la ventana de 72 h | Libro de consumidos con `flock` (R2.8) y caducidad ≤ 24 h (R2.6) | Se retiran el recibo propio, el de descarte y la ventana; vale el libro de SE-488 y su vigencia de 24 h |
| Orden de aplicación por `merge_sha_base` y fusiones pendientes | Cada recibo ata `cid@huella` y no existe cola | Se retiran `merge_sha_base`, la cola de pendientes y los casos N18, N21 y N22 de la versión anterior; el orden se resuelve en D4 |
| Orden `yema aprobar-pr` con `--pr` | R5: la aprobación pasa por `yema aprobar`, `activar` y `transicion` con el recibo, y `yema solicitar` crea la PR | Se retira la orden nueva |
| Ventana de la fusión de 72 h y la identidad de agente como pregunta abierta | 24 h máximas; R3 resuelve la separación de identidades | Rige SE-488 |

## Decisiones propias de SE-548

### D1 — La huella del contrato

El objeto `{id, huella}` de SE-488 lleva la huella sha256 **completa** (64 hex) de `contrato.huella(c)`, la misma función que `contrato.vigente()` usa en cada decisión. No hay «forma vista» ni «forma resuelta»: el contrato **no viaja** en la PR, se queda en `~/.yema/contratos/`, y lo que se aprueba es esa huella. Reglas de Yema:

- `yema solicitar <id>` calcula la huella del contrato tal como está en el estado privado y la pone en el objeto. Solo admite contratos en `borrador`, `cuestionado`, `candidato` o `en_revision` y con `contrato.errores()` vacío.
- Al aplicar, Yema recalcula `contrato.huella(c)` y la compara con la del recibo. Si el contrato cambió, no se aplica (R2.6 de SE-488 da «no vigente» y la huella distinta no se consume).
- El atajo de 8 caracteres de la terminal no sirve con un recibo: se compara la huella completa.
- La aprobación que Yema escribe en el contrato (la firmada con HMAC por `firma.py`) cubre también `via` y la referencia al recibo (`github:<sha12>`), de modo que alterarlas invalida la firma. Las aprobaciones antiguas, sin esos campos, siguen verificando.
- **Límite heredado de SE-488.** El fichero que la operadora fusiona solo muestra id y huella: un resumen determinista, no el texto del contrato. Para decidir con información, la pregunta con opciones que Savia le hace antes lleva el efecto del contrato en lenguaje llano. Es un aviso, no una autoridad. Mejorar lo que el fichero muestra es un cambio de SE-488, no de esta spec.

### D2 — Un solo contrato activo: `sustituye` atómico

La regla se mantiene: un puntero `ACTIVO`, una vigencia. Sustituir pasa a ser **una operación atómica declarada en el propio contrato**, no una secuencia de órdenes humanas:

- Un contrato puede llevar `sustituye: "<id>"`. Es un campo material: entra en la huella y, por tanto, queda atado al recibo que la persona fusiona.
- Al aplicar un recibo para un contrato con `sustituye`, Yema ejecuta una transacción atómica: suspender el contrato `sustituye` (estado `suspendido`, motivo «sustituido por <id> con recibo github:<sha12>») → aprobar y activar el nuevo → mover el puntero `ACTIVO`. Si cualquier paso falla, no se toca nada y `ACTIVO` queda como estaba.
- «Activo» es lo que devuelve `puerta.activo()` (puntero `ACTIVO` con firma, política y huella en regla), no el puntero a secas. Si `puerta.activo()` devuelve un contrato y no es el de `sustituye`, falla. Si no devuelve ninguno, `sustituye` se admite solo si apunta al id del puntero `ACTIVO` (D3).
- Sin `sustituye`, un contrato de otro id se rechaza como hoy mientras haya un contrato activo.
- Un contrato nuevo no amplía por ello la autoridad total: pasa por los mismos `errores()` y la misma huella, y suspender el anterior es fail-safe.

### D3 — `puerta.activo()` y el estado tras encender la vía

- **Encender la vía invalida el contrato activo.** `aprobacion_github` (SE-488 R5) cambia `huella_politica`, y `puerta.activo()` ya exige política en regla: C-0010 deja de ser vigente al habilitar y `puerta.activo()` devuelve `None`.
- **No hay reaprobación de la misma versión.** `_aprobar` no admite el estado `activo` («no se puede aprobar desde el estado activo»), y esta spec no lo cambia. Volver a tener un contrato vigente es una **enmienda del mismo id** (versión mayor, huella nueva) o un contrato nuevo, aprobados con recibo. La operadora no tiene terminal, así que la reaprobación por TTY que proponía la versión anterior no es camino.
- **Con `puerta.activo()` en `None` y un puntero `ACTIVO` presente, `sustituye` es obligatorio** y debe apuntar a ese id. Sin él, un contrato de otro id entraría y dejaría el anterior en `activo` sin suspender. Si no hay puntero `ACTIVO`, cualquier contrato válido puede ser el primero.
- `puerta.activo()` sigue comprobando firma, política y huella en cada decisión. No se añade ninguna rama que se lo salte.

### D4 — Precondiciones de Yema, consumo y orden entre recibos

SE-488 R2.8 obliga a **consumir el recibo antes de ejecutar la acción**: si la acción falla, el recibo queda gastado y hace falta otro. Para que un error de uso no gaste una aprobación humana válida, Yema comprueba **antes de consumir**, sin escribir nada, lo que depende de su propio estado:

1. el contrato `<id>` existe y su huella actual es la del recibo (D1);
2. `contrato.errores()` está vacío;
3. el estado de origen admite aprobar (D3);
4. `sustituye` cumple D2 y D3 frente a `puerta.activo()` y al puntero `ACTIVO`;
5. el `<id>` y la `--huella` de la orden, si se pasan, coinciden con el recibo.

Si una precondición falla, la orden se rechaza con la causa y **no se consume** el recibo ni se escribe nada: el recibo sigue valiendo hasta su caducidad (24 h) y se puede aplicar corrigiendo la orden o el orden. Un id erróneo o una huella errónea, escritos por un agente o por una errata, no pueden anular la aprobación de la persona. Solo después de pasar todas se invoca el consumo de SE-488 (R2.8, bajo `flock`) y **a continuación** se ejecuta la transacción atómica de D2.

**Orden entre recibos: sin cola.** Cada recibo ata un `cid@huella` exacto. Si la PR de C-0011 (`sustituye: C-0009`) se fusiona antes que la de C-0009 (`sustituye: C-0010`), la precondición 4 la rechaza sin consumirla; se aplica C-0009 y después C-0011 con el mismo recibo, sin PR nueva, mientras no pasen 24 h. Si caduca antes, se emite otra, y esa nueva no la bloquea ninguna otra: no hay pendientes que cuenten.

**Si falla la transacción tras consumir**, no se toca nada y `ACTIVO` queda como estaba, pero el recibo queda gastado (R2.8 manda) y hace falta otro. Se prueba con un fallo inyectado después de suspender.

### D5 — C-0009 y C-0010

| Caso | Resolución |
|---|---|
| Enmienda de C-0010 (mismo id) | Contrato `C-0010` con `version` mayor, recibo para su huella nueva. Sin `sustituye`: el id coincide con el activo. |
| Activar C-0009 | `C-0009` con `"sustituye": "C-0010"`. Al aplicar el recibo, C-0010 pasa a `suspendido` y C-0009 a activo, en un solo paso. |
| Enmendar C-0010 con C-0009 activo | Ya no es una enmienda: C-0010 está suspendido y desde `suspendido` no se aprueba. Se aprueba un **contrato nuevo** (id nuevo, p. ej. C-0011, con las cláusulas de C-0010 enmendadas) con `"sustituye": "C-0009"`. |
| Activar C-0009 justo después de habilitar la vía | C-0010 no es vigente (D3). `"sustituye": "C-0010"` se admite porque apunta al puntero `ACTIVO`. Si se enmendó C-0010 antes, rige la regla normal. |
| Que ambos rijan a la vez | **No se admite.** Si la operadora los quiere simultáneos, la salida es fundir las cláusulas de C-0009 en la enmienda de C-0010 (OQ-2). |

### D6 — `yema revocar`, suspender y volver

`suspender` y `revocar` siguen sin TTY (es la dirección segura). `revocado` es terminal y desde `suspendido` no se aprueba: no existe «reactivar». El camino de vuelta a tener un contrato vigente es un contrato nuevo (id nuevo, con `sustituye` si hay otro activo) o una enmienda del activo (mismo id, versión mayor), cada uno con su recibo. D2 revoca o suspende sin TTY y para volver pide esa aprobación por fusión.

## Casos negativos propios (con test; fallan cerrado)

Los casos de la verificación del recibo (autor, firma, cadena, caducidad, consumo, trasplante) los cubre SE-488 AC-1 y AC-1b; no se repiten.

| # | Caso | Resultado esperado |
|---|---|---|
| N1 | Contrato modificado tras emitir el recibo (huella actual distinta) | rechazo «no vigente»; no se consume |
| N2 | Recibo de otro id aplicado a este contrato | rechazo «inválido»; no se consume |
| N3 | Huella errónea en la orden sobre un recibo válido; después, la llamada correcta | la primera se rechaza sin escribir nada ni consumir; la segunda se aplica |
| N4 | Id erróneo en la orden sobre un recibo válido; después, el correcto | igual que N3 |
| N5 | Contrato de otro id con `ACTIVO` presente y sin `sustituye` | rechazo; con `sustituye` a un id que no es el activo, también |
| N6 | `sustituye` apunta al activo: aplicar y fallo inyectado tras suspender | `ACTIVO` y estados como estaban; el recibo queda gastado (R2.8) |
| N7 | Recibos fuera de orden: C-0011 (`sustituye: C-0009`) antes que C-0009 | C-0011 se rechaza sin consumir; tras aplicar C-0009 se aplica C-0011 con el mismo recibo |
| N8 | Aprobación aplicada con `via` o referencia al recibo alterados, o la política cambiada | `puerta.activo()` la rechaza (firma o política no casan) |

## Riesgo y revisión

- **Riesgo L4, núcleo de autoridad de Yema.** Toca el único punto donde Yema decide que una persona aprobó. Un fallo aquí convierte la autoridad en una casilla que un agente puede marcar.
- **TDD cruzado obligatorio.** Dos juegos de tests independientes, escritos antes del código y sin verse entre ellos: uno de Claude y otro de Codex (otro proveedor). El código pasa **ambos** sumados. Los casos N1–N8 se reparten: los pares los escribe Claude, los impares Codex; cada juego añade al menos dos casos propios. Sin el juego de Codex la implementación no se da por completa.
- **PR que fusiona ella.** Se implementa en la PR de Yema que ya exige R5 de SE-488, por rama `agent/*` y en borrador. La fusiona la operadora; esta spec en Savia, también. Ningún agente la aprueba ni la fusiona. Esta spec, por tocar su autoridad, no se aprueba por la vía que extiende: la primera activación por fusión se hace tras fusionar la implementación, no antes.
- **Puerta de comprensión.** Toca a una persona. La escena de SE-488 (R6) y la de los casos de D5 se confirman con ella antes de implementar y se prueban con el contrato real C-0009 en el móvil.

## Slices

| Slice | Contenido | Dependencia |
|---|---|---|
| S0 | Decidir OQ-2 con la operadora (pregunta con opciones). | — |
| S1 | Tests rojos de Claude (N pares) y de Codex (N impares), con el verificador de SE-488 real y un espejo de prueba. | S0 |
| S2 | En la PR de Yema de R5: huella completa en `yema solicitar` (D1) y comprobación antes de consumir (D4); firma de la aprobación ampliada. | S1, R5 de SE-488 |
| S3 | `sustituye` transaccional (D2, D3) y caso de fallo inyectado (N6). | S2 |
| S4 | Prueba real con C-0009 fusionada desde la app en el móvil. | S3, AC-7 de SE-488 |

## Criterios de aceptación

- **AC-1.** Con un recibo `yema-contrato` válido de SE-488, `yema aprobar`, `activar` y la transición a `aprobado` o `activo` proceden sin TTY ni ticket, y solo entonces. Sin recibo, o con uno que SE-488 no da por bueno, el comportamiento actual no cambia.
- **AC-2.** Cada caso N1–N8 tiene un test que falla antes de la implementación y pasa después; se muestran las dos salidas. Cada caso N1–N8 se prueba con el verificador real de SE-488, no con uno simulado.
- **AC-3.** Existen dos juegos de tests independientes (Claude y Codex) y el código pasa ambos.
- **AC-4.** Con `aprobacion_github` ausente, los tests actuales de aprobación por TTY y por ticket pasan sin cambios.
- **AC-5.** `puerta.activo()` rechaza un contrato cuya aprobación tenga `via` o la referencia al recibo alterados, o la política modificada (N8).
- **AC-6.** `sustituye` es atómico: un fallo inyectado en cualquier paso deja `ACTIVO` y los estados como estaban (N6).
- **AC-7.** No se añade ningún formato, recibo ni libro propios: la comprobación del recibo es una llamada a `scripts/approval-receipt.py` y el consumo usa el libro de SE-488.
- **AC-8.** La operadora aprueba C-0009 pulsando fusionar en la app de GitHub en el móvil, sin teclear nada, y la sustitución de C-0010 ocurre en un solo paso. Se mide en el piloto de SE-488 (AC-8 de SE-488).

## Preguntas abiertas (decide la persona)

- **OQ-2. C-0009 y C-0010.** ¿Rigen en sucesión (una sustituye a la otra) o se funden en un solo contrato? Recomendada: fundir las cláusulas de C-0009 en la enmienda de C-0010 si el alcance es el mismo; si no, sucesión con `sustituye`.

Las preguntas de la versión anterior sobre la identidad de agente (OQ-1) y los contratos con rutas privadas (OQ-3) desaparecen: la primera se resuelve en R3 de SE-488 y la segunda no existe, porque el contrato no viaja.
