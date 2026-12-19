---
status: APPROVED
approved_at: 2026-10-06
approved_by: "operadora, AskUserQuestion 2026-10-06 (con las recomendaciones de Savia)"
delta_approved: "gonzalezpazmonica 2026-10-13, delta «niveles con proveedor en la nube»: N3+ sin pregunta y N2 con recibo"
priority: P1
developer_type: agent-team
created: 2026-10-06
author: Savia
phase: A
risk: L3
related_specs: [SE-428, SE-432, SE-434]
origin: "Validación e2e del caso «gallinero autónomo» en Savia Space (2026-10-06): 2 de 7 pasos OK. Esta spec cubre los huecos G-01 (crear proyecto), G-02 (crear cúpula y escribir notas), G-03 (adjuntar contexto a una sesión), G-06 (traza en modo interactivo) y G-07 (guardar el resultado). Diseño interno SS30. Decisiones D30-1..D30-6 y D23-14 (reformulada tras D-MODEL-CLOUD (inferencia en la nube por defecto)) resueltas con la recomendación de Savia el 2026-10-06."
timeline:
  - from: "2026-10-06"
    learned: "2026-10-06"
    value: "PROPOSED"
    source: "spec-lifecycle:auto"
  - from: "2026-10-13"
    learned: "2026-10-13"
    value: "APPROVED"
    source: "spec-lifecycle:auto"
---
# SE-436 — Savia Space: proyectos y cúpulas desde Space

## Problema

La validación e2e del caso «gallinero autónomo» intentó hacer, solo desde la UI de Space, un caso de uso normal: crear un proyecto con su cúpula, diseñar con el motor usando esa cúpula y guardar el resultado. Se quedó en 28 sobre 100. Lo que existe funciona; lo que falla son funciones que no existen:

- **G-01:** no se puede crear un proyecto. Solo existe `GET /api/v1/projects`, y los proyectos salen de `config.json`, que se edita a mano.
- **G-02:** no se puede crear una cúpula ni escribir notas. La capa de conocimiento es de solo lectura. Con el directorio vacío, la UI no avisa de que falta ni dice cómo crearla.
- **G-03:** no se puede adjuntar una cúpula o unas notas a una sesión. Hubo que escribir las rutas en el prompt.
- **G-06:** en modo interactivo no hay traza ni recibos de un run. REPLAY dice «solo modo mediado», y `GET /api/v1/engine/receipts` responde 503.
- **G-07:** el resultado solo vive en el hilo del chat. No hay forma de guardarlo como nota de la cúpula ni como fichero del proyecto.

Además pesan dos hechos:

- Desde D-MODEL-CLOUD, la inferencia va por defecto a un proveedor de nube y el contenido N2 o superior no puede salir en silencio. La recomendación anterior para adjuntar notas («solo N1 y solo con modelo local») deja hoy cero casos útiles por defecto.
- El registro de cúpulas por defecto de SaviaVaults (`savia-vaults.domes.json`) es un fichero versionado en el repositorio. Si una cúpula creada desde Space se registrara ahí, sus nombres y rutas se publicarían.

## Objetivo

Que una persona haga el caso completo desde la UI, sin tocar ficheros a mano:

1. crear el proyecto «Gallinero autónomo» con su cúpula;
2. escribir notas en ella;
3. adjuntarlas a una sesión, sabiendo qué sale y hacia qué proveedor;
4. guardar el resultado como nota o como fichero del proyecto;
5. revisar después qué hizo el motor.

Con tres garantías:

- **solo la persona escribe:** el agente propone y la persona acepta;
- **cada escritura deja un recibo;**
- **nada N2 o superior sale hacia la nube sin una confirmación explícita.**

## Diseño

### 1. Proyecto (G-01; D30-1, D30-6)

- Un proyecto de Space **es un proyecto de Savia**: vive en `projects/{slug}/` del workspace, que git ignora por la regla `projects/*`. `config.json` (estado privado de Space, modo 0600) guarda solo el **binding**.
- `ProjectConfig` pasa a `schemaVersion: 2` y gana un campo, `root`: el slug relativo a `projects/`. Las configuraciones v1 se migran al cargar, sin `root`, y quedan como proyectos «sin carpeta».
- `POST /api/v1/projects`. Entrada:
  `{title: string 1..80, slug: string, description: string ≤ 280, dome: {mode: NEW | EXISTING | NONE, domeId?: string, level?: N1 | N2}, registerInWorkspace: boolean, expectedConfigRevision: Hash, idempotencyKey: Key}`
- Salida 201: `{project: ProjectSummary, receipts: WriteReceipt[]}`.
- Lo que crea:
  - `projects/{slug}/CLAUDE.md` mínimo: título, descripción y la línea «Proyecto creado desde Savia Space». Sin instrucciones para agentes.
  - la cúpula, si `dome.mode = NEW` (§2);
  - el binding, con escritura atómica (fichero temporal y `rename` en el mismo directorio) y copia de la revisión anterior;
  - con `registerInWorkspace: true`, una fila en la tabla de proyectos de `CLAUDE.local.md`, que git ignora.
- Validación:
  - El slug cumple `^[a-z0-9]+(-[a-z0-9]+)*$` y tiene como máximo 48 caracteres; si no, 400 `INVALID_SLUG`.
  - Si `projects/{slug}/` ya existe: 409 `SLUG_TAKEN`. Nunca se reutiliza ni se sobrescribe un directorio.
  - Si `expectedConfigRevision` está desfasada: 409 `STALE_REVISION`.
- Enlazar un proyecto que ya existe es otra acción, `POST /api/v1/projects/link` con `{slug, …}`. Solo escribe el binding.
- La alta es un acto de la persona en la UI emparejada (cookie `HttpOnly` y `SameSite=Strict`, con comprobación de Host y Origin). El motor y sus procesos no tienen esa cookie, así que no pueden crear proyectos. Esto cumple D-MED-8: la configuración escribible por el agente no amplía su propio entorno.

### 2. Cúpula y notas (G-02; D30-2, D30-3)

- **Cúpula de proyecto:** `projects/{slug}/vault/`, con la plantilla de vault de proyecto (`00-Index` … `99-Inbox`). **Cúpula de workspace:** `vaults/{name}/`. Ambas son repositorios git de SaviaVaults, y git ignora las dos rutas.
- **Registro:** las cúpulas creadas desde Space se registran en un **registro local no versionado**, que SaviaVaults fusiona con el registro base (D30-2). Space nunca escribe en el registro versionado. Si SaviaVaults no admite todavía un registro local, S2 lo añade primero.
- **Niveles:**
  - Space crea cúpulas N1 y N2.
  - N3, N4 y N4b se crean por CLI. En Space aparecen como objetos opacos: nombre, nivel y la leyenda «fuera del alcance de Space», sin contenido (D30-3).
  - Una nota nunca tiene un nivel inferior al de su cúpula.
- **API:**

| Método y ruta | Entrada | Salida |
|---|---|---|
| `POST /api/v1/domes` | `{name, projectId \| null, level: N1 \| N2, description ≤ 280, idempotencyKey}` | 201 `{dome, receipt}` |
| `GET /api/v1/domes/{id}/notes/{path}` | — | 200 `{path, content, contentHash, level, frontmatter}` |
| `PUT /api/v1/domes/{id}/notes/{path}` | `{content, expectedHash: Hash \| null, idempotencyKey}` | 200 o 201 `{note, receipt}`; 409 `STALE_CONTENT` |

- **Cómo escribe:** por MCP con `vault_write`, que hace un commit git con el hash, usando una credencial de **escritura** separada de la lectora. Si no hay MCP, escribe el fichero y hace un commit en la cúpula por directorio, y lo declara.
- **Frontmatter de toda nota escrita por Space:** `title`, `confidentiality`, `provenance: person | generated`, `source_session`, `receipt`, y `trust: untrusted` cuando la procedencia es `generated`. Esta última marca solo la quita la persona, editando la nota a mano.

### 3. Escritura segura: propuestas y recibos (G-07)

- **Quién escribe:** solo Space, por una acción de la persona. El agente nunca escribe en una cúpula ni en un proyecto a través de Space.
- **`Proposal`:** `{id, sessionId, runId | null, origin: PERSON | AGENT, target: {kind: NOTE | PROJECT_FILE, domeId | projectId, path}, content, contentHash, baseHash | null, rationale ≤ 500, state: PENDING | ACCEPTED | REJECTED | EXPIRED, createdAt}`. Caduca a los 7 días.
  - Se crea desde un mensaje del asistente, con «Guardar como nota» o «Guardar en el proyecto»: `POST /api/v1/sessions/{id}/proposals`.
  - O la crea el agente con la tool MCP de Space `space_propose_write {target, content, rationale}`, que **solo crea la propuesta**.
- **Aceptar:** `POST /api/v1/proposals/{id}/accept {content, contentHash, expectedBaseHash}`. La persona ve el destino, el nivel y el diff contra `baseHash`, y puede editar antes de aceptar. Si la base cambió: 409 `STALE_CONTENT` y la UI recalcula el diff. Rechazar: `POST /api/v1/proposals/{id}/reject`.
- **`WriteReceipt`:** `{receiptId, kind: PROJECT_CREATE | DOME_CREATE | NOTE_WRITE | FILE_WRITE | ATTACH_CONSENT, target: {kind, id, relPath}, contentHash, previousHash | null, origin: PERSON | AGENT_PROPOSAL, proposalId | null, principal, at, signature: JWS | null, unsignedReason: string | null}`. Se guarda en el journal de Space. Lleva firma cuando se resuelva D23-15; hasta entonces va sin firma y lo declara en `unsignedReason`.
- **Rutas:**
  - relativas;
  - segmentos `[A-Za-z0-9._-]`, sin `..` y sin `.` inicial;
  - profundidad ≤ 4 y ≤ 200 caracteres; `.md` en las notas;
  - contenido ≤ 256 KiB;
  - ningún componente puede ser un symlink, y se comprueba por descriptor, no por texto.
- **Destinos denegados para `PROJECT_FILE`** (403 `PATH_DENIED`): `.git/`, `.claude/`, `.opencode/`, `CLAUDE.md`, `AGENTS.md`, `opencode.json` y `*.local.*`. Un agente no puede proponer sus propias instrucciones.

### 4. Adjuntar contexto (G-03; D23-14)

- **Dos formas:**
  - **notas:** el contenido exacto va en línea. Como máximo 8 notas y 16 KiB por nota, marcadas `untrusted_source`.
  - **cúpula por referencia:** el índice y la raíz van en el prompt, y el motor lee bajo demanda.
- Adjuntar nunca escribe y nunca cambia los permisos de `opencode.json`.
- **API:** `PUT /api/v1/sessions/{id}/attachments`. Entrada:
  `{items: ({kind: NOTE, domeId, path, contentHash} | {kind: DOME, domeId})[1..8], providerProfileId, expectedRevision, idempotencyKey}`
- Salida: `AttachmentSet = {revision, items, destination: CLOUD | LOCAL, egressPreview: {bytes, hashes, levels}, requiresConfirmation: boolean}`.
- **Política por nivel y destino** (D23-14 resuelta con la opción (d), aprobada el 2026-10-06):

| Nivel | Destino LOCAL | Destino CLOUD |
|---|---|---|
| N1 | se adjunta | se adjunta |
| N2 | se adjunta | solo tras `POST /api/v1/sessions/{id}/attachments/{revision}/confirm {payloadHash}`, que deja un recibo `ATTACH_CONSENT` |
| N3, N4, N4b | fuera del alcance de Space (D30-3) | 403 `LEVEL_NOT_ALLOWED`, siempre |

- Un `payloadHash` que no coincide con la vista previa da 409 `CONTEXT_CHANGED`.
- **Límite declarado:** en modo interactivo, el motor puede leer cualquier fichero que su configuración permita. Adjuntar solo es una frontera de confidencialidad si lo respalda el guard de §5.

### 5. Guard de cúpulas en el motor (D30-4)

- Un hook registrado en el bus de Space y en el plugin savia-gates lee las raíces y los niveles del registro fusionado:
  - **escritura** del motor (`edit`, `write` o `bash` que escriba) dentro de la raíz de una cúpula → `ask`, con el mensaje «Usa una propuesta: Guardar como nota»;
  - **lectura** de una cúpula N3, N4 o N4b con un proveedor de nube, en modo interactivo o mediado → `deny` con `LEVEL_NOT_ALLOWED`, sin pregunta. Lo privado nunca se resuelve con una pregunta. La denegación queda en la traza y en el registro de decisiones;
  - **lectura** de una cúpula N2 que no está adjunta, en modo interactivo con un proveedor de nube → `ask` con la cúpula, el nivel y el proveedor. Se pregunta una vez por cúpula y sesión, y la respuesta queda en el registro de decisiones. Si la persona acepta, Space deja un recibo `ATTACH_CONSENT` de esa cúpula para la sesión, y cada fichero leído bajo ese consentimiento queda en la traza con su `contentHash`. Si rechaza, las lecturas siguientes de esa cúpula en la sesión dan `deny`;
  - la regla vale igual para las lecturas por las tools MCP `vault_*` que para `read`, `grep`, `glob` o `bash`.
  - **Deuda declarada del servidor (revisión de la PR #1714):** el filtro de salida a la nube del servidor de cúpulas (`SAVIA_VAULTS_CLIENT`) solo está en el transporte MCP. Los transportes A2A y HTTP de ficheros no lo aplican: un cliente de nube que los use no tiene esa barrera. Además, una cúpula sin `confidentiality` en el registro del servidor se trata como no N3+ y sale a la nube (el guard del motor, en cambio, rechaza un nivel no válido); cerrar ese caso por defecto queda pendiente junto a SE-481.
- **En modo mediado con motor de nube**, las cúpulas N2 o superiores no son visibles para el motor: el motor corre con las **máscaras N2** de SE-434 (requisito FS-6b, cuando esté integrado en SE-434). Por eso la pregunta con recibo de N2 de este apartado es solo de modo interactivo; en mediado, el contenido N2 solo entra por adjuntos (§4). Además rige SE-434: las cúpulas son de solo lectura en el sandbox. **Límite declarado:** mientras FS-6b no esté integrado en SE-434, las cúpulas siguen visibles en mediado. Space aplica entonces estas reglas de lectura a cada permiso de herramienta del motor que decide en mediado (incluidas las tools MCP `vault_*`); solo las lecturas por `bash` dentro del sandbox quedan fuera.

### 6. Traza en modo interactivo (G-06; D30-5)

- Cada run persiste una **traza observada**: spans de pasos y tool calls, cada uno con `{tool, argsHash, resultHash, durationMs}`, permisos con su decisor (`OPENCODE_CONFIG` o `PERSON`), hooks disparados y las decisiones del registro de decisiones. No incluye los prompts completos.
- La traza va etiquetada «observada, sin mediación» y **sin firma**. No es un `AgentRunReceipt`.
- `GET /api/v1/sessions/{id}/trace` y `GET /api/v1/runs/{id}/trace` la devuelven, y REPLAY la muestra con la misma vista que en mediado.
- En interactivo, `GET /api/v1/engine/receipts` responde 200 `{mode: "INTERACTIVE", items: [], writeReceipts: […]}`, nunca 503.

### 7. UX en el escritorio infinito

- **Paleta:** «Nuevo proyecto», «Enlazar proyecto», «Nueva cúpula», «Nueva nota», «Adjuntar a la sesión», «Guardar como nota» y «Guardar en el proyecto».
- **Estados vacíos:**
  - con solo el proyecto de demostración, una tarjeta «Crea tu primer proyecto»;
  - con la capa de conocimiento sin cúpulas, «No hay cúpulas. Crear una».
- **Hoja de alta** de proyecto, con tres campos: nombre (el slug se deriva y se puede editar), descripción y cúpula (nueva con nivel N1 o N2, existente, o ninguna). Debajo, «Se creará» lista las rutas relativas.
  - Al crear, el objeto aparece en un hueco libre del Universo sin mover nada de lo que ya colocó la persona.
  - La cámara lo enfoca, y un aviso enlaza el recibo.
- **Nota:** editor markdown con vista previa en el panel enfocado. El nivel y la procedencia son de solo lectura. Guardar deja un recibo.
- **Adjuntar:** se arrastra la nota o la cúpula a la sesión, o se usa el chip «+ Contexto» del compositor. El **anillo de contexto** muestra cada adjunto con su nivel y su destino («Nube · {proveedor}» o «Local»). Si hace falta confirmación, el anillo lo dice y abre la vista previa.
- **Ontología** (SE-432):
  - tipos nuevos: `Proposal` (capa de trabajo, con insignia de pendiente) y `Receipt` de escritura;
  - enlaces nuevos: `PROPOSES` (sesión → propuesta), `WRITES` (recibo → nota o fichero) y `ATTACHED_TO` (nota o cúpula → sesión, con soporte `DECLARED`).
- **Traza:** una pestaña «Traza» en el inspector de sesión y en el de run, que sobrevive a recargar la página.

### 8. Decisiones (resueltas el 2026-10-06: la operadora aprobó la recomendación de Savia en cada una)

El diseño de §1–§7 aplica estas decisiones, todas resueltas con la recomendación de Savia (operadora, 2026-10-06).

| ID | Pregunta | Opciones | Decisión (recomendación aprobada) | Afecta a |
|---|---|---|---|---|
| D30-1 | Dónde vive un proyecto creado desde Space | (a) en `projects/{slug}/` del workspace, con el binding en `config.json`; (b) solo en el estado privado de Space; (c) no crear: solo enlazar proyectos que ya existen | **(a)**: un único proyecto para Savia y para Space, y la regla de leer `projects/{nombre}/CLAUDE.md` sigue valiendo. (b) crea proyectos que Savia no ve; (c) deja G-01 sin resolver | S1, AC1–AC4 |
| D30-2 | Dónde se registran las cúpulas nuevas | (a) en el registro base versionado de SaviaVaults; (b) en un registro local no versionado que SaviaVaults fusiona con el base; (c) en un registro propio de Space que solo lee Space | **(b)**: (a) publica nombres y rutas en el repositorio; (c) deja la cúpula invisible para el MCP y para los demás frontends | S2, AC5 |
| D30-3 | Qué niveles crea y muestra Space | (a) crea N1 y N2; N3, N4 y N4b se crean por CLI y aparecen opacos; (b) crea todos los niveles y muestra el contenido N3 o superior solo con inferencia local; (c) solo N1 | **(a)** ahora; **(b)** cuando se resuelva la semántica de revocación de N2 y superiores (D-N2). (c) no sirve para proyectos de empresa | S2, AC8; S4, AC15 |
| D23-14 | Adjuntar notas de las cúpulas a sesiones del motor (reformulada tras D-MODEL-CLOUD) | (a) solo con modelo local; (b) solo notas N1, a cualquier proveedor; (c) nunca; (d) por nivel y destino: N1 sin fricción; N2 hacia la nube solo con vista previa, confirmación y recibo; N3 o superior nunca hacia la nube; con un perfil local, N1 y N2 sin el paso extra | **(d)**. Con la inferencia local desactivada por defecto, (a) deja adjuntar inservible; la combinación anterior, (a) y (b), da cero casos útiles por defecto. (d) cumple «nada N2 o superior a la nube en silencio» y da uso real | S4, AC13–AC16 |
| D30-4 | Lecturas y escrituras directas del motor sobre cúpulas en modo interactivo | (a) declararlo y no hacer nada; (b) guard con `ask`: escritura en una cúpula, y lectura de una cúpula N2 o superior no adjunta con proveedor de nube; (c) denegar | **(b)**. Con (a), adjuntar no protege nada, porque el motor lee lo que su configuración permite; (c) rompe la paridad del modo interactivo | S5, AC17–AC18 |
| D30-5 | Traza de los runs en modo interactivo | (a) traza observada, persistida y sin firma; (b) `AgentRunReceipt` firmado también en interactivo; (c) nada | **(a)**: (b) aparenta una mediación que en interactivo no existe; (c) deja G-06 abierto | S6, AC19–AC21 |
| D30-6 | Registrar el proyecto nuevo en `CLAUDE.local.md` | (a) siempre, de forma automática; (b) con una casilla visible, marcada por defecto; (c) nunca | **(b)**: Savia conoce el proyecto sin pasos manuales, y la persona ve y decide qué se escribe fuera de `projects/{slug}/` | S1, AC1 |

## Slices

| Slice | Contenido | Depende de | Aceptación |
|---|---|---|---|
| S1 | Binding v2, migración, `POST /api/v1/projects` y `/link`, hoja de alta, estado vacío, recibos `PROJECT_CREATE` | — | AC1–AC4 |
| S2 | Registro local de cúpulas, `POST /api/v1/domes`, lectura y escritura de notas, editor, recibos `DOME_CREATE` y `NOTE_WRITE` | S1 | AC5–AC8 |
| S3 | `Proposal`, «Guardar como nota» y «Guardar en el proyecto», tool `space_propose_write`, aceptar y rechazar, destinos denegados | S2 | AC9–AC12 |
| S4 | Adjuntos, política por nivel y destino, vista previa y confirmación, anillo de contexto | S2 (D23-14 resuelta) | AC13–AC16 |
| S5 | Guard de cúpulas en el bus de Space y en savia-gates | S2 (D30-4 resuelta) | AC17–AC18b |
| S6 | Traza observada en interactivo, pestaña Traza y receipts con 200 | — | AC19–AC21 |

Orden: S1 → S2 → (S3 en paralelo con S4) → S5. S6 va en paralelo desde el principio. El e2e del gallinero se repite al final como AC22.

## Criterios de aceptación

Datos de prueba comunes:

- proyecto «Gallinero autónomo», con slug `gallinero-autonomo`;
- cúpula de proyecto `gallinero`, de nivel N2, en `projects/{slug}/vault/`;
- nota `00-Index/requisitos.md` con el texto «Presupuesto máximo: 400 €. Puerta automática al amanecer y al anochecer.»

**S1**
- **AC1:** `POST /api/v1/projects` con los datos comunes y `dome.mode = NEW` responde 201. Crea `projects/{slug}/CLAUDE.md` y `projects/{slug}/vault/`, añade el binding con `root` igual al slug y devuelve dos recibos (`PROJECT_CREATE` y `DOME_CREATE`). `git status` del workspace no muestra ficheros nuevos versionables.
- **AC2:** repetir la alta con el mismo slug da 409 `SLUG_TAKEN`, y el directorio no cambia (mismo hash del árbol). Con el slug `Gallinero_1` da 400 `INVALID_SLUG`. Con `../x` da 400 y no crea nada fuera de `projects/`.
- **AC3:** con `expectedConfigRevision` desfasada (porque la config se editó a mano entre medias), da 409 `STALE_REVISION` y `config.json` queda byte a byte como estaba. Una config v1 de ejemplo carga, se migra a v2 y conserva sus proyectos.
- **AC4:** una petición a la API de alta sin la cookie de la UI emparejada, como la haría un proceso del motor, recibe 401 y no crea nada. Test e2e en la UI: con solo el proyecto de demostración aparece «Crea tu primer proyecto»; tras crear, el objeto está en el Universo, la cámara lo enfoca y ningún objeto colocado a mano ha cambiado de posición.

**S2**
- **AC5:** tras crear la cúpula, el registro versionado de SaviaVaults no cambia (mismo hash) y la cúpula figura en el registro local. La capa de conocimiento la lista con nivel N2.
- **AC6:** `PUT` de `00-Index/requisitos.md` con `expectedHash: null` responde 201, con un commit en la cúpula y un recibo `NOTE_WRITE` cuyo `contentHash` coincide con el del fichero. El frontmatter lleva `provenance: person`. `GET` de la nota devuelve el contenido exacto.
- **AC7:** un segundo `PUT` con un `expectedHash` antiguo da 409 `STALE_CONTENT`, sin escribir nada. Con un symlink en `00-Index` que apunte fuera de la cúpula, da 403 `PATH_DENIED` y el destino del symlink no cambia.
- **AC8:** crear una cúpula N3 desde la API da 422 `LEVEL_NOT_ALLOWED`. Una cúpula N4 creada por CLI aparece en la capa como opaca, sin contenido, y `GET` de sus notas da 403.

**S3**
- **AC9:** «Guardar como nota» sobre un mensaje del asistente crea una propuesta `PENDING` con `origin: PERSON`. Hasta aceptar no hay ningún fichero nuevo. Al aceptarla se escribe una nota con `provenance: generated` y `trust: untrusted`, y un recibo con `origin: PERSON` y `proposalId`.
- **AC10:** cuando el agente llama a `space_propose_write` con el destino `10-PBIs/puerta.md` de la cúpula `gallinero`, se crea una propuesta con `origin: AGENT` y no se escribe nada. Aceptarla deja un recibo con `origin: AGENT_PROPOSAL`. Rechazarla deja el estado `REJECTED` y ningún fichero.
- **AC11:** una propuesta de `PROJECT_FILE` hacia `CLAUDE.md`, `.claude/x.md`, `.opencode/agents/a.md` o `opencode.json` da 403 `PATH_DENIED`.
- **AC12:** aceptar con un `expectedBaseHash` desfasado da 409 `STALE_CONTENT`, y la UI muestra el diff recalculado.

**S4**
- **AC13:** adjuntar una nota N1 con un perfil de nube responde `requiresConfirmation: false`. El prompt que recibe el motor contiene el texto exacto de la nota dentro del bloque marcado `untrusted_source`.
- **AC14:** adjuntar `requisitos.md` (N2) con un perfil de nube responde `requiresConfirmation: true`. Sin confirmar, enviar un turno no incluye el contenido. Al confirmar con el `payloadHash` de la vista previa se crea un recibo `ATTACH_CONSENT`, y el siguiente turno sí lo incluye. Con un `payloadHash` alterado en un carácter da 409 `CONTEXT_CHANGED`.
- **AC15:** adjuntar una nota N3 o N4 con un perfil de nube da 403 `LEVEL_NOT_ALLOWED`, siempre.
- **AC16:** en la UI, el anillo de contexto muestra `requisitos.md · N2 · Nube · {proveedor}` y la leyenda «requiere confirmación». Mover la nota por el plano no cambia la selección ni la vista previa.

**S5**
- **AC17:** en interactivo, un `edit` del motor sobre `00-Index/requisitos.md` de la cúpula `gallinero` produce `ask` con el mensaje de propuesta. La misma orden fuera de cualquier cúpula sigue la configuración de `opencode.json` sin cambios.
- **AC18:** en interactivo, con un perfil de nube, un `read` del motor sobre una cúpula N2 no adjunta produce `ask` la primera vez. Si se permite, queda un recibo `ATTACH_CONSENT` de la cúpula para la sesión y la respuesta figura en el registro de decisiones; la segunda lectura de la misma cúpula en la misma sesión no pregunta, y ambas quedan en la traza con su `contentHash`. Si se rechaza, la segunda lectura da `deny`.
- **AC18b:** con un perfil de nube, en interactivo y en mediado, un `read` del motor sobre una cúpula N4 da `deny` con `LEVEL_NOT_ALLOWED` sin preguntar, y la petición al proveedor no contiene ningún byte de la cúpula. Lo mismo con N3 y N4b, y con `vault_read` sobre esa cúpula. En mediado, la denegación la decide Space sobre el permiso de la herramienta; con FS-6b integrado, además la cúpula no existe para el motor. Con un perfil local, la regla no aplica.

**S6**
- **AC19:** un run interactivo que lee 3 ficheros deja una traza con 3 spans `read`, cada uno con `argsHash` y `resultHash`. Tras recargar la página, la pestaña Traza muestra los mismos 3 spans.
- **AC20:** en interactivo, `GET /api/v1/engine/receipts?limit=50` responde 200 con `mode: "INTERACTIVE"`, y abrir REPLAY no produce errores de consola.
- **AC21:** la traza interactiva lleva la etiqueta «observada, sin mediación» y no tiene campo de firma. Ninguna vista la presenta como `AgentRunReceipt`.

**Conjunto**
- **AC22:** el e2e del gallinero, sin precarga manual, completa los pasos de crear el proyecto (2), crear la cúpula (3), la sesión con la cúpula adjunta (4) y el journal con la traza (7), y guarda el resultado como nota con recibo.

## Fuera de alcance

- G-04 (la búsqueda «#» no encuentra notas de las cúpulas), G-05 (abrir una nota no muestra su contenido) y G-08 (las tarjetas de herramientas desaparecen al recargar) se corrigen por separado. S2 y S6 reutilizan esos arreglos si llegan antes; no los duplican.
- Crear desde Space cúpulas N3, N4 o N4b, y mostrar su contenido (queda pendiente de D-N2).
- Firmar los recibos (D23-15).
- Las preguntas de `/project-new` sobre la herramienta de PM, los entornos y Azure DevOps.
- Borrar proyectos o cúpulas desde Space.
- Aprobar propuestas desde el móvil (llega con la bandeja móvil de SE-430).

## Riesgos

- **Inyección persistente:** un resultado guardado vuelve después como contexto. Se mitiga con `trust: untrusted` en el frontmatter, con que nada se adjunta solo y con el marcado `untrusted_source` al adjuntar.
- **Escritura en el workspace desde la web:** CSRF, path traversal y symlinks. Se mitiga con la comprobación de Host y Origin, las reglas de rutas por descriptor y la lista de ficheros de instrucciones denegados.
- **Fatiga de confirmación en N2:** si molesta, se cambia el alcance (una confirmación por cúpula y sesión), nunca el nivel.
- **Registro de cúpulas versionado:** si se escribe el registro base, se publican nombres y rutas. Lo comprueba AC5.
- **Migración de la config:** `config.json` usa `deny_unknown_fields`. Una config v2 abierta por un binario v1 falla con un error claro, nunca en silencio.
- **Credencial de escritura de Vaults:** es nueva y va separada de la lectora. Si falta, se escribe por directorio y se declara en el recibo.

## Deltas aprobados

- **Niveles con proveedor en la nube.** Las lecturas del motor sobre cúpulas N3, N4 o N4b se deniegan
  sin pregunta (§5). Las de N2 piden confirmación y dejan recibo `ATTACH_CONSENT`, como los adjuntos
  de §4, solo en modo interactivo. La denegación de N3+ aplica en los dos modos. La regla cubre
  también las tools MCP `vault_*`. En mediado con motor de nube, las cúpulas N2+ quedan ocultas al
  motor (máscaras N2, FS-6b). AC18 revisado y AC18b nuevo. La spec sigue APPROVED.

## Enmienda 2026-12-03: concesión diaria de cúpula (S5b)

**Motivo de la versión:** decisión humana — el 2026-12-03 la operadora eligió «Concesión diaria de cúpula»; también seguridad: es un camino nuevo que baja un `ask` a `pass`, con falla cerrado y paridad TS.

Decidida por la operadora el 2026-12-03 («Concesión diaria de cúpula»). Problema: Claude Code no aporta `dome_context`, así que el guard asume nube y nada adjunto y pregunta por cada lectura de una cúpula N2 (por ejemplo Labs): un aviso por fichero. La enmienda no cambia ningún otro delta: N3 o superior sigue en `deny` y la escritura del motor dentro de una cúpula sigue en `ask`.

**Concesión.** Un fichero local, fuera del repositorio, `~/.savia/dome-grants/<cúpula>.json` (el contrato es esa ruta fija; las pruebas la sustituyen con variables de entorno que el guard no promete a nadie). Campos, todos obligatorios:

| Campo | Contenido |
|---|---|
| `cupula` | id de la cúpula; igual al nombre del fichero sin `.json` |
| `nivel` | nivel máximo concedido; solo `"N2"` |
| `emitida` | `YYYY-MM-DDTHH:MM:SS`, hora local |
| `caduca` | mismo formato; `emitida < caduca`, como mucho 16 h después y en el mismo día local que `emitida` (nunca más allá de las 23:59:59 de ese día) |
| `emisor` | texto no vacío: quién la emitió (el guion pone el usuario del sistema) |

**Quién la crea.** Solo `scripts/dome-grant.sh <cúpula> [horas]`. La cúpula debe estar en el registro fusionado y ser N2; las horas (por defecto 16) se recortan al fin del día. El guion está pensado para la lista `ask` de permisos: aprobar el aviso es el acto humano, igual que `merge-sprint.sh grant`. Las reglas `deny` de Edit, Write y Bash sobre `~/.savia/dome-grants/` (formato `//**/`) y el guard reducen las vías por las que el motor podría crearla o editarla; no las cierran: una regla `deny` casa el texto de la orden y el guard decide por la forma, así que una ruta construida dentro de un intérprete (`python3 -c`) o por un comodín (el guard no lleva regla de comodín: bloqueaba órdenes normales) escapa a ambos. La garantía frente a intérpretes es del sandbox o del modo mediado, y la concesión no es más fuerte que eso: cualquier proceso con el mismo uid puede fabricar un fichero válido. Las reglas `deny` las añade la operadora a mano, no esta enmienda. `SAVIA_DOME_GRANTS_DIR` y `SAVIA_DOME_GRANT_NOW` son para pruebas y las lee el guard igual que `SAVIA_SPACE_DOMES_FILE`: quien controla el entorno del hook ya es raíz de confianza, también el de un proceso hijo (`SAVIA_DOME_GRANTS_DIR=/ruta claude -p …` acepta una concesión fabricada fuera de `~/.savia`, donde las reglas `deny` no llegan). Cualquier orden que mencione `dome-grant.sh` o `dome-grants` y no sea un lector conocido ni un test pregunta. La lista es cerrada y es la del código (`READ_ONLY` y `GIT_READ` en `.claude/hooks/lib/dome_guard.py`, gemelas en TS): lectores `cat`, `ls`, `head`, `tail`, `grep`, `wc`, `stat`, `du`, `diff`, `nl`; `git` con `log`, `diff`, `show`, `status`, `blame`, `ls-files`, `ls-tree`, `grep`, `rev-parse`, `shortlog` o `cat-file` (solo `-C` como opción previa; sin `--output`, sin `-O` ni su forma agrupada `-nO`, sin `--open-files-in-pager` ni sus abreviaturas); y tests `bats`, `pytest` o `python -m unittest|pytest` cuyos argumentos que mencionan la concesión sean `.bats` o `.py`. Todo lo demás pregunta, aunque no lo escriba ni lo ejecute (p. ej. `echo scripts/dome-grant.sh`), y en `agent/*` se deniega; esos lectores y tests pasan. Es conservador a propósito: no se intenta adivinar si la orden escribe o ejecuta.

**Límite declarado (decisión de la operadora, 2026-12-03).** Pregunta: «La concesión diaria de cúpula no se puede hacer infalsificable: un agente que corre con tu mismo usuario siempre encuentra otra forma de escribir el fichero que la guarda no reconoce. ¿Cómo seguimos?». Respuesta literal: «Límite declarado». Se acepta como el resto de la guarda: impide lo evidente, y las reglas `deny` de la configuración de la operadora cubren Edit, Write y Bash sobre la ruta escrita en claro.

- **La guarda es léxica.** Un agente con el mismo usuario puede fabricar una concesión con formas que no reconoce. La revisión r1 fabricó la concesión sin aviso con `cd ~/.sav* && cd dome-gr* && touch g.json`, `cd ~/.[s]avia/dome-grant[s] && touch g.json` y `cd ~ && cd .s*/dome* && touch g.json`; una regla de forma por comodín las cerraba, pero bloqueaba órdenes normales (`cd ~ && mkdir {src,docs}`, `cp [abc].txt …`, una nota con `{` o `?` escrita con un heredoc en `~/.savia/`) y en `agent/*` las denegaba. Decisión de la orquestadora (2026-12-03): los falsos bloqueos son peores que el hueco que tapan; la regla se retiró y el límite queda declarado. También escapan una ruta troceada o calculada dentro de un intérprete (`python3 -c "open('.sa'+'via/dome-grants/g.json','w')"`) o una variable (`x=.sav; cd ~/${x}ia`). Cada variante cerrada deja otra; no se persiguen más.
- **Lo que protege de verdad son las reglas `deny`** de la operadora, exactas: `Edit(//**/.savia/dome-grants/**)`, `Write(//**/.savia/dome-grants/**)` y `Bash(*/.savia/dome-grants*)`. Casan el texto de la orden: cubren la ruta escrita en claro, no una ruta construida.
- **El impacto queda acotado.** Fabricar una concesión solo da lectura de cúpulas N2 sin el aviso por fichero. Las cúpulas N3 o superiores siguen en `deny`, escribir sigue en `ask` y la concesión caduca como tarde a las 23:59:59 del día de emisión.

**Qué hace el guard.** `dome_guard.py` y su gemelo `dome-guard.ts` leen la concesión vigente de la cúpula y la añaden a `granted`. Solo afecta al veredicto de lectura de una cúpula N2 con nube: pasa en vez de preguntar. No cambia nada más. Una lectura concedida sigue dejando la marca de sesión (SE-462 S1).

**Falla cerrado.** La concesión se ignora (el guard decide como antes: `ask`, o `deny` si la cúpula es N3+) si: el directorio de concesiones es un enlace, no es un directorio, es de otro usuario o admite escritura de grupo u otros; el fichero es un enlace, no es regular, es de otro usuario, admite escritura de grupo u otros o pesa más de 4096 bytes; el JSON no es un objeto válido o le falta un campo o sobra uno; `cupula` no coincide con el fichero o con la cúpula; `nivel` no es exactamente `"N2"`; las fechas no cumplen el formato o son imposibles; `emitida` está en el futuro; `caduca` ya pasó; la ventana supera las 16 h o cruza la medianoche local; el id de la cúpula no es un nombre de fichero simple (`[A-Za-z0-9_.-]`, sin empezar por `.`).

**Criterios de aceptación.**

- **AC23:** con una concesión vigente de `gallinero` (N2), un `read` de una nota suya en nube pasa; sin concesión sigue preguntando. El `grep`, el `glob` y un `cat` de bash sobre la cúpula pasan igual.
- **AC24:** la concesión es por cúpula: la de `gallinero` no afecta a `otra`, que sigue preguntando. Una concesión cuyo `cupula` no coincide con su nombre de fichero se ignora.
- **AC25:** con la concesión vigente, un `read` de una cúpula N3 sigue en `deny`, también si existe un fichero de concesión con `nivel: "N3"` para ella; una con `nivel` distinto de `"N2"` no concede nada.
- **AC26:** con la concesión vigente, un `edit`, un `write` o un bash que escribe dentro de la cúpula siguen en `ask` con el aviso de propuesta. La concesión es solo de lectura: escribir en una cúpula es proponer, y la propuesta la revisa la persona (§3).
- **AC27:** concesión caducada, con `emitida` futura, con ventana de más de 16 h, que cruza la medianoche, con JSON malformado, con campos de más o de menos, con fechas imposibles, con otra cúpula: la lectura pregunta como hoy.
- **AC28:** concesión como enlace simbólico, con permisos de escritura de grupo u otros, con el directorio de concesiones en las mismas condiciones, o de otro propietario: la lectura pregunta como hoy.
- **AC29:** el hook bash y la regla TS de savia-gates dan la misma decisión y el mismo motivo para cada caso anterior (tabla compartida `tests/hooks/fixtures/dome-guard-cases.json` y `tests/hooks/test-dome-guard-parity.bats`).
- **AC30:** `scripts/dome-grant.sh` crea la concesión con el formato anterior y permisos 0600 en un directorio 0700; rechaza una cúpula desconocida, N3 o superior, un id que no es un nombre simple y unas horas fuera de 1..16 o no numéricas; recorta a las 23:59:59; y no deja un fichero que el guard luego ignore.

**Reglas que añade la operadora (no se editan desde el repositorio).** En `ask`: `Bash(bash scripts/dome-grant.sh:*)` con la ruta tal como la use el cliente. En `deny`, sobre la ruta de concesiones: `Edit(//**/.savia/dome-grants/**)`, `Write(//**/.savia/dome-grants/**)` y `Bash(*/.savia/dome-grants*)`, cuidando el formato `//**/` (`**/` no casa en worktrees fuera del proyecto).

## Enmienda 2026-12-17: estados de cobertura en la búsqueda de cúpulas (PROPOSED)

**Estado de la enmienda:** PROPOSED, 2026-12-17. No aprobada: no se implementa nada hasta que la operadora la apruebe (regla 8). La spec sigue APPROVED en lo anterior.

Motivo de la versión: dato nuevo (E4-E6 verificados en el código el 2026-12-17). Además, decisión de la operadora del 2026-12-17: adoptar solo este hueco del inventario de la tesis sobre cúpulas federadas (Savia Labs, privado), que retoma un hallazgo previo de Labs.

### Problema (verificado en el código el 2026-12-17)

Una persona que busca en sus cúpulas puede recibir «sin resultados» cuando en realidad una cúpula le fue denegada, falló o respondió solo en parte. Se verificaron los dos síntomas con el código actual (Vaults en `main` c3af0f531; Space en la rama `agent/fix-20261215-aud4-space-engine`, ca52f03d, cuyo fichero `vaults.rs` coincide con `origin/main` de Space en lo que sigue).

| # | Hecho | Dónde |
|---|---|---|
| E1 | Vaults ya separa estados por cúpula en `vault_rag`: `ok`, `stale`, `degraded`, `denied`, `timeout`, `error`, `not_indexed`. Las denegadas «se declaran, nunca se omiten». | `projects/savia-vaults/src/rag/types.ts:8`, `src/rag/service.ts:479-501`, `src/rag/format.ts:44` |
| E2 | La respuesta de `vault_rag` no tiene estado global: la persona o el cliente deben deducirlo de la lista `domes[]`. `routeSearch` calcula un peor estado por cúpula (`rank`), pero tampoco publica uno global. | `src/rag/format.ts:33-48`, `src/retrieval/runner.ts:109,160,289` |
| E3 | `vault_search` y `vault_query` (una sola cúpula) devuelven `isError: true` con texto `Error: …`, sin campo que distinga denegación de fallo. Todo error del servidor (`AuthError`, `RagError`, excepciones) sale por el mismo `errorResult`. | `src/server/mcp.ts:34-42,441-454,591-600,642-644` |
| E4 | **Confirmado: error → denegada.** El cliente de Space convierte cualquier `isError: true` en `ToolError::Denied`. | Space `crates/space-server/src/vaults.rs:53-57` |
| E5 | **Confirmado: denegada → lista vacía.** `Denied` se traduce en `Ok(vec![])` en la búsqueda (y en `None` en lista y lectura). | Space `vaults.rs:192-199,202-214` |
| E6 | **Confirmado: la denegación por cúpula se pierde.** `parse_rag` solo marca `degraded` en cada acierto; una cúpula con `denied`, `error` o `timeout` y cero aciertos no deja rastro. Si todas fallan, el resultado es `[]` con éxito. | Space `vaults.rs:70-96` |
| E7 | Los consumidores heredan el hueco: candidatos de contexto (`"warnings": []` fijo), carril local (`hits` vacío; solo un fallo de transporte da «las cúpulas no responden») y la consulta «#» del chat. | Space `app.rs:663-676`, `local_lane.rs:226-249`, `knowledge_layer.rs:383-391` |
| E8 | Fuga posible: la cúpula denegada por nivel se declara con su nombre y nivel en `detail` (`cloudEgressDenial`), y la denegación del autorizador usa el mensaje del `AuthError`. | `src/security/egress.ts:24-29`, `src/rag/service.ts:494-500`, `src/auth/controller.ts:104-127` |
| E9 | No es el mismo hueco, y ya está bien: `scripts/learning-recall.sh:313-318` trata un fallo del buscador como error (`SEARCH_FAILED`), no como «sin aciertos». Los hooks (`dome_guard.py`, telemetría de descubrimiento) no consumen resultados de búsqueda. | — |
| E10 | **Arreglo previo, alcance limitado.** El commit `b05e4ea12` (`emptyDomesError`, caso 19) hace que `vault_domes` nunca devuelva `[]` si el registro tenía cúpulas activas: `forbidden` si hubo denegación, error interno si desapareció. Está sin fusionar (solo en `agent/integra-20261210-tarde`, no en `main`). Alcance: solo cubre `vault_domes`: no toca `vault_search`, `vault_rag`, `vault_query` ni el cliente de Space, que conservan E2-E6 tal cual. | `projects/savia-vaults/src/server/domes-empty.ts:8-13`, uso en `src/server/mcp.ts` (bucle de `vault_domes`) |

La falta de un estado global (E2) y de una señal de error distinta de la denegación (E3) obligan al cliente a adivinar; Space adivina mal (E4-E6).

### Decisión de ubicación

La enmienda va aquí porque SE-436 §4 define cómo Space consume las cúpulas y su Delta «niveles con proveedor en la nube» fija qué se deniega. SE-429 solo describe la API de Space y SE-541 mide otra cosa (si los fragmentos cubren los términos de la pregunta: `covered/partial/not_covered`); no se solapan, pero hay que no confundirlas (ver «Relación con SE-541»).

### Vocabulario cerrado

Estados **por cúpula** (cinco, no hay más):

| Estado | Significa | Mapeo desde Vaults hoy |
|---|---|---|
| `completa` | La cúpula se consultó entera y con su índice al día. | `ok` |
| `parcial` | Se consultó, pero con menos garantía: índice atrasado o solo lexical. Hay resultados utilizables. | `stale`, `degraded` |
| `denegada` | La persona no puede leer esta cúpula. No se sabe (ni se dice) si existe. | `denied`, y cúpula desconocida |
| `error` | Debía consultarse y falló. | `error`, `timeout` |
| `no_consultada` | No se buscó en ella: sin índice, cortacircuitos abierto o fuera del alcance pedido. | `not_indexed`, `skipped` de federación |

Estado **global** de la respuesta, calculado solo con las cúpulas pedidas:

1. `completa`: todas las cúpulas pedidas son `completa`. Cero resultados con estado `completa` sí es «sin resultados».
2. `denegada`: todas son `denegada`.
3. `error`: ninguna es `completa` ni `parcial`, y no todas son `denegada`.
4. `parcial`: cualquier otro caso (al menos una `completa` o `parcial`, y alguna que no es `completa`).

Orden de gravedad por cúpula, para el peor caso: `completa` < `parcial` < `no_consultada` < `error` < `denegada`. Esto no es SE-541: allí `partial` mide cobertura de términos de una respuesta; aquí mide la fiabilidad del acceso. Una respuesta tiene los dos ejes y no se mezclan.

### Reglas

1. **Nunca «completa» por omisión.** Una respuesta global con alguna cúpula `parcial`, `error`, `denegada` o `no_consultada` no puede presentarse ni etiquetarse como completa, ni en la API ni en Space ni en el texto que el motor recibe.
2. **Nunca vacía por fallo.** Ningún consumidor convierte `denegada`, `error` o `no_consultada` en lista vacía, `None` o «sin resultados». Un resultado vacío solo se muestra como «sin resultados» si el estado global es `completa`.
3. **Contrato en Vaults.** `vault_rag` añade `coverage: {state, domes: [{state, count?}]}` con los estados cerrados (se conserva `domes[].status` por compatibilidad). `vault_search` y `vault_query` devuelven, en error, un campo `kind` con `denied` o `error` (nunca el mensaje de un `AuthError` literal). Una cúpula inexistente y una no visible dan el mismo `denied` y el mismo texto.
4. **No revelar cúpulas invisibles.** La respuesta de una denegación no incluye el nombre, el nivel, la ruta ni el número de notas de la cúpula. Si la persona la nombró en la petición, se repite lo que ella escribió y nada más. Con `domes: '*'`, las denegadas se cuentan sin nombre (`denegadas: n`). `detail` de una denegación es un texto fijo, sin `cloudEgressDenial` ni mensaje del autorizador. Aplica los principios §10 y §16 de la tesis (Savia Labs, privado); no se cita su ruta.
5. **Cliente de Space.** Distingue por `kind`: un `isError` con `denied` es `denegada`; con `error`, `error`; transporte caído o JSON ilegible, `error`. Se retira el comentario «tool-level errors read as denied». `parse_rag` devuelve el estado por cúpula, no solo `degraded` por acierto.
6. **Consumidores.** Candidatos de contexto, carril local y consulta «#» propagan el estado global y por cúpula. El campo `warnings` de candidatos deja de ser fijo `[]`. Un fallo parcial no tira los resultados válidos: se muestran junto al aviso.
7. **Lo que no cambia.** El filtrado por nivel (N3+ fuera de `*`), los permisos y los recibos no se tocan; esta enmienda solo etiqueta lo que ya ocurre.

### Qué ve una persona en Space

Texto base, sin siglas ni códigos; el estado visible es siempre el global y, al desplegar, el de cada cúpula nombrada por la persona.

| Estado global | Lo que dice Space |
|---|---|
| `completa`, con resultados | Los resultados, sin aviso. |
| `completa`, sin resultados | «No hay nada sobre esto en tus cúpulas.» |
| `parcial` | Los resultados y encima: «Esta búsqueda no es completa: alguna cúpula respondió con información atrasada o incompleta. Puede faltar algo.» Al desplegar: qué cúpulas (las que ella nombró) y por qué. |
| `denegada` | «No tienes acceso para buscar aquí. Si debería ser así, pídele acceso a quien administra la cúpula.» Sin «sin resultados». |
| `error` | «No he podido buscar ahora mismo. No significa que no haya nada. Reintenta en un momento.» Con botón de reintentar. |
| mezcla con alguna `denegada` | Los resultados de las demás y: «En una parte de las cúpulas no tienes acceso, así que no la he mirado.» Sin nombrarla si ella no la pidió. |

El texto que recibe el motor lleva el mismo estado global, para que no afirme que «no existe» algo que no pudo mirar.

### Criterios de aceptación

Cada AC lleva su caso negativo. Pruebas con cúpulas de ejemplo y un autorizador que deniega o falla a demanda; los de Space se ejecutan con un `vaults` de pruebas que habla el protocolo real.

- **AC31 (completa):** con dos cúpulas `ok` y resultados, el estado global es `completa` y no hay aviso. **Negativo:** con una cúpula `ok` y otra `stale`, el global no es `completa` y la interfaz muestra el aviso de `parcial`.
- **AC32 (parcial):** con una cúpula `degraded`, el global es `parcial`, los resultados válidos se conservan y el aviso aparece. **Negativo:** no se presenta como `completa` aunque el número de resultados sea el pedido.
- **AC33 (denegada):** con todas las cúpulas denegadas, el global es `denegada`, Space muestra el texto de acceso y la API no devuelve lista vacía con éxito. **Negativo:** `Denied` ya no se traduce en `Ok(vec![])`; un test falla si ese camino reaparece.
- **AC34 (error):** con el servidor MCP caído, con `isError` de tipo `error`, con JSON ilegible y con `timeout`, el global es `error` y se ofrece reintentar. **Negativo:** nunca se muestra «sin resultados» ni se dice que no hay nada.
- **AC35 (no consultada):** con una cúpula sin índice (`not_indexed`) o con el cortacircuitos abierto, su estado es `no_consultada` y el global no es `completa`. **Negativo:** no cuenta como `completa` con cero aciertos.
- **AC36 (mezcla):** con una cúpula `completa`, otra `denegada` y otra `error`, el global es `parcial`, los aciertos de la `completa` se muestran y el aviso menciona la falta de acceso y el fallo. **Negativo:** un fallo parcial no descarta los aciertos válidos, ni se oculta al final.
- **AC37 (no revelar):** con una cúpula N3 de nombre `secreta-x` que la persona no nombró y `domes: '*'`, la respuesta no contiene `secreta-x`, su nivel ni su ruta, solo `denegadas: n`. **Negativo:** una cúpula inexistente y una denegada dan respuestas idénticas byte a byte (mismos `kind`, texto y forma). Aplica a `vault_rag`, `vault_search`, `vault_query` y a lo que Space devuelve al navegador.
- **AC38 (contrato):** `vault_rag` incluye `coverage` con el estado global y por cúpula, con los cinco estados y solo ellos; `vault_search` y `vault_query` devuelven `kind`. **Negativo:** un estado fuera del vocabulario cerrado hace fallar el test de contrato en ambos lados.
- **AC39 (consumidores):** candidatos de contexto, carril local y «#» propagan el estado; `warnings` refleja `parcial` y `error`. **Negativo:** con todo `denegada` ninguno devuelve una lista vacía sin estado.
- **AC40 (regresión):** `learning-recall.sh` sigue tratando el fallo del buscador como error (E9) y un test lo fija. **Negativo:** no se introduce ningún consumidor nuevo que convierta fallo en vacío.

### Slices propuestas (para después de aprobar)

1. **S-A Vaults:** `coverage` en `vault_rag` y `kind` en errores de `vault_search`/`vault_query`; nombres fuera de las denegaciones (AC33, AC37, AC38).
2. **S-B Space:** cliente y `parse_rag` con estados; consumidores y textos (AC31-AC36, AC39).
3. **S-C contrato y regresión:** prueba de contrato compartida y AC40.

Orden: S-A antes de S-B (el cliente de Space necesita el campo `kind`). Cada slice es una PR y se revisa por separado, con la persona como revisora (regla 8).

### Relación con SE-541 y con SE-429

SE-541 (gate de no cubierto) decide si el contenido devuelto cubre la pregunta (`covered/partial/not_covered`) y no cambia por esta enmienda. Los dos ejes se muestran juntos: «parcial» en esta enmienda es sobre acceso e índice; en SE-541, sobre términos. SE-429 define la API de Space que transporta el estado y se actualiza cuando se implemente la enmienda.

### Fuera de alcance

- Tocar los permisos, los niveles o el filtrado por nivel.
- Medir calidad de recuperación (SE-489, SE-541).
- Reordenar o fusionar resultados de cúpulas federadas.
- Reintentos automáticos: la persona decide si reintenta.

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode v1.14 |
|---|---|---|
| API de proyectos, cúpulas, notas, propuestas y adjuntos | No aplica: cliente propio de Space | No aplica: servidor de Space |
| Tool `space_propose_write` | Tool MCP del servidor MCP de Space | La misma tool, servida por MCP al motor `opencode serve` |
| Guard de cúpulas (S5) | Hook PreToolUse registrado en `.claude/settings.json`, ejecutado por el bus de Space | Regla en el plugin `savia-gates` con la misma entrada y la misma salida (`ask`) |
| Adjuntos (S4) | No aplica | Texto del prompt que se envía con `prompt_async` |
| Traza (S6) | No aplica | Eventos SSE `/event` del motor (`tool.*`, `permission.*`) persistidos por Space |

### Verification protocol

- [ ] Funciona en runtime OpenCode: AC17, AC18 y AC19 se ejecutan con el motor `opencode serve` real.
- [ ] El guard de S5 se prueba con la misma entrada en el hook bash y en `savia-gates`, y ambos dan la misma decisión.
- [ ] Si añade hooks, quedan registrados en el plugin `savia-gates`: el guard de cúpulas de S5.

### Portability classification

- [x] **DUAL_BINDING**: el guard de S5 se implementa a la vez como hook de Claude Code (ejecutado por el bus de Space) y como regla de `savia-gates` para OpenCode, desde su slice. La tool `space_propose_write` se sirve por MCP a cualquiera de los dos motores. S1–S4 y S6 son API y UI propias de Space, sin binding de frontend.
