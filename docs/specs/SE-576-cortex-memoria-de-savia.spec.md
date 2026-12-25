---
status: APPROVED
approved_slices: [S1]
priority: P1
developer_type: agent-single
created: 2026-12-24
author: Savia
phase: A
risk: L3
human_surface: true
related_specs: [SE-352, SE-431, SE-473, SE-486, SE-488, SE-514, SE-515, SE-536, SE-546]
origin: "Encargo de la operadora del 2026-12-24: foco en Savia como harness y en Cortex; hoy Cortex se puede consultar por MCP y nada de Savia lo usa. Inventario contrastado con main e21ec2b29 y con savia-cortex d862ddc. Solo spec."
timeline:
  - from: "2026-12-24"
    learned: "2026-12-24"
    value: "PROPOSED"
  - from: "2026-12-24"
    learned: "2026-12-24"
    value: "APPROVED"
---

# SE-576 — Cortex como memoria de Savia

> **Qué es y qué no es.** Define qué memoria manda, cómo entra un recuerdo con el visto bueno de la persona y cómo se usa citándolo. No mueve documentos ni lecciones a Cortex ni crea otro almacén de lecciones.
>
> **APPROVED solo para S1** (2026-12-24). S2 a S5 no están aprobados. S1 nace apagado: el adaptador está en `scripts/cortex-memory.py` y ningún hook queda registrado. Guía y prueba: [guide-cortex-memory.md](../guides/guide-cortex-memory.md).

## Problema

Savia escribe memoria en varios sitios, casi todo sin que la persona lo vea, y ninguno decide qué sigue siendo cierto. Cortex sí tiene retirada de registros con historial, pero no lo usa ningún componente de Savia: en este repositorio solo aparece nombrado en la política de fusiones, en el CHANGELOG y en specs.

## En Claude Code

Es el caso principal. La pregunta que lo pide, literal (2026-12-24): «¿Cómo lo planteas para cuando operemos por aquí, por Claude Code, que es la mayoría del tiempo?». No hay pantalla nueva: todo ocurre en el chat, en el terminal del ordenador o en la app del móvil con sesión remota, que es la misma sesión vista desde fuera.

Las escenas usan datos inventados. **Los dibujos son el diseño previsto, no capturas:** el aspecto en pantalla no se ha comprobado en ninguno de los dos sitios.

### La pregunta

Es la pregunta interactiva del propio Claude Code (`AskUserQuestion`). En el terminal:

```text
 Memoria
 ¿Guardo esto? «Las propuestas de cambio se agrupan, no se abren sueltas».
 Sale de lo que decidiste hoy.

 > 1. Guardar
      Queda en tu memoria
   2. No guardar
      Borro la frase y no te la vuelvo a proponer igual
   3. Ahora no
      No guardo nada; te lo pregunto otro día
   4. (fila de texto libre, la añade el programa)
```

En el móvil, la misma pregunta como tarjeta:

```text
 Savia · Memoria
 ¿Guardo esto? «Las propuestas de cambio se agrupan,
 no se abren sueltas». Sale de lo que decidiste hoy.

 [ Guardar    ]
 [ No guardar ]
 [ Ahora no   ]
 [ Otra respuesta… ]
```

Después, en el chat: «Guardado. Es el recuerdo 1.», solo cuando el registro se ha comprobado (sección 3 dice qué sale si falla). Solo «Guardar» escribe; cualquier otro texto en la fila libre no guarda nada. Una tanda de dos a cuatro va en una sola pregunta con varias pantallas, y las respuestas llegan juntas al enviar: si se abandona a medias, no se guarda ninguna.

### El objeto canónico

Cada pregunta de la llamada a `AskUserQuestion` es exactamente este objeto. Solo cambian `TEXTO` y `ORIGEN`, que salen del pendiente; el hook lo compara entero (AC-3).

```json
{"question": "¿Guardo esto? «TEXTO». Sale de ORIGEN.",
 "header": "Memoria",
 "options": [
  {"label": "Guardar", "description": "Queda en tu memoria"},
  {"label": "No guardar", "description": "Borro la frase y no te la vuelvo a proponer igual"},
  {"label": "Ahora no", "description": "No guardo nada; te lo pregunto otro día"}],
 "multiSelect": false}
```

`ORIGEN` es una frase como «lo que decidiste hoy» o «lo que acabas de pedir», con la misma lista de caracteres permitidos y sin « ni ». El texto que se registra es el que hay entre la primera « y el último «». Sale de ».

### «¿Qué recuerdas?»

Terminal y móvil, igual:

```text
 Tú     ¿qué recuerdas?

 Savia  Recuerdo esto:
        1. «Las propuestas de cambio se agrupan, no se abren sueltas».
           Lo aprobaste el 24 de diciembre.
        2. «Antes de publicar se repasan las pruebas».
           Lo aprobaste el 24 de diciembre.
```

Nada más: ni resumen, ni consejo, ni oferta de olvidar. Sin recuerdos: «No tengo ningún recuerdo guardado.» Con Cortex sin responder: «No puedo leer tu memoria: ahora no hay memoria verificada.»

La lista la debe escribir un hook al recibir el mensaje, sin pasar por el modelo, que así no puede añadir nada. El programa permite contestar de ese modo (`UserPromptSubmit` con bloqueo y motivo), pero puede añadir una cabecera que parezca un error y no está documentado que se vea en el móvil. Si la prueba del móvil falla en eso, el hook entrega la lista al modelo para que la copie, y AC-17 mide que no añade nada. La frase se reconoce entera («¿qué recuerdas?», con o sin signos y tildes); «¿qué recuerdas de la reunión?» es una pregunta normal.

### «Olvida el 2» (S2)

```text
 Tú     olvida el 2

 Olvidar
 ¿Olvido el recuerdo 2? «Antes de publicar se repasan las pruebas».

 > 1. Sí, olvídalo
   2. No, consérvalo
   3. (fila de texto libre, la añade el programa)
```

En el móvil, los mismos dos botones. Después: «Olvidado. Desde ahora no lo uso. Lo que ya se habló en conversaciones anteriores no se borra.» Escribir «sí» en el chat no confirma: solo vale el botón.

### Cuando Savia usa un recuerdo (S2)

```text
 Tú     prepara los cambios de hoy

 Savia  Hecho: van juntos en una sola propuesta.
        Lo tengo en cuenta porque lo aprobaste el 24 de diciembre:
        «Las propuestas de cambio se agrupan, no se abren sueltas»
        (recuerdo 1).
```

### «Recuerda que…»

```text
 Tú     recuerda que las actas se cierran el mismo día

 Memoria
 ¿Guardo esto? «las actas se cierran el mismo día».
 Sale de lo que acabas de pedir.

 > 1. Guardar     2. No guardar     3. Ahora no
```

**Construido en S1.** La operadora lo aprobó expresamente el 2026-12-24: «Si escribes "recuerda que…", saldría en ese momento». La garantía no está en saber quién escribió el mensaje sino en la pregunta: ese texto solo abre la pregunta, y sin un «Guardar» de la persona no se guarda nada.

- **Qué lo dispara:** un mensaje que empieza por «recuerda que», en un terminal interactivo y atendido. El hook toma el texto escrito detrás, sin reescribir; el modelo solo hace la llamada con ese objeto, y si termina sin hacerla el `Stop` se lo pide una vez. «Recuérdame que…» es un recordatorio y no dispara nada.
- **Pasa el mismo filtro que las propuestas de Savia:** si pasa de 280 caracteres, lleva un carácter no permitido o el filtro de nivel lo rechaza, Savia dice por qué y no pregunta. Si ya está vigente, dice su número y tampoco pregunta. El mensaje sigue su camino: no se bloquea ni se recorta.
- **Vale para su turno:** con el siguiente mensaje, lo pedido y no mostrado se descarta; si la sesión no vuelve, caduca al cambiar el día y se borra la próxima vez que el adaptador abre su estado. «Sin contestar» no deja pendiente ni vuelve en la tanda. «Ahora no» sí lo deja pendiente, con el origen «lo que pediste con recuerda que». «Ahora no» sobre un texto ya rechazado no lo deja pendiente (AC-15).
- **No gasta la tanda del día y tiene tope propio:** tres preguntas al día por «recuerda que», entre todas las sesiones, contadas al mostrarlas.
- **Si llega de una tarea programada:** entra igual que un mensaje tecleado (comprobado, mismos campos y mismas variables). La pregunta se abre, queda sin contestar y no se guarda. Cuesta dos cosas: la sesión queda esperando hasta que alguien conteste o la cierre, y esa pregunta cuenta para el tope. Si alguien la ve y pulsa «Guardar», es el sí de una persona.
- **Texto rechazado antes:** pedido con «recuerda que» se vuelve a preguntar (recomendación de D7); Savia por su cuenta sigue sin proponerlo.

### Cuándo pregunta

| Quién lo empieza | Momento | Tope |
|---|---|---|
| Savia | Al cerrar una tarea que la persona pidió, nunca en medio | Una tanda al día, de hasta cuatro |
| La persona, con «recuerda que…» | En el momento | Tres al día; no cuenta para la tanda (D6) |

El programa no avisa de que una tarea ha terminado: avisa de que un turno termina (`Stop`). El hook solo recuerda que hay algo pendiente; si la tarea está cerrada lo juzga el modelo. Y la pregunta **no caduca con sesión remota**: la sesión queda esperando hasta que alguien conteste. Por eso va al final. Sin respuesta no se guarda nada, ese día no se pregunta más y otro día se vuelve a preguntar.

### Sesiones sin nadie delante

| Caso | Lee | Pregunta o guarda | Cómo se corta |
|---|---|---|---|
| `claude -p` y trabajos lanzados así | Sí | Nunca | Sin receptor de permisos el programa retira la pregunta interactiva (probado); con receptor (`--permission-prompt-tool` o `canUseTool`) sí la ofrece (documentación de hooks). La barrera en los dos casos es el hook: además de `CLAUDE_CODE_SESSION_ATTENDED` = `1`, solo deja preguntar con un `CLAUDE_CODE_ENTRYPOINT` comprobado como interactivo; cualquier otro valor, o ninguno, bloquea. `claude -p` da `sdk-cli` y atención `0`; ninguna de las dos variables está documentada |
| Subagentes | Sí | Nunca | El hook recibe `agent_id` (documentado) |
| Sesión en segundo plano de Claude Code | Sí | Nunca | Da `CLAUDE_CODE_ENTRYPOINT` = `cli`, como un terminal. La delatan `CLAUDE_CODE_SESSION_ATTENDED` = `0` y `CLAUDE_JOB_DIR` (probado con `--bg`, sin documentar); cualquiera de las dos bloquea |
| Turno que arranca solo (aviso de un subagente o de una tarea, mensaje de otra sesión) | Sí | Nunca | El programa también ejecuta ahí el hook del mensaje; llegan envueltos en una etiqueta. Una tarea programada en un terminal no: ver abajo |

«Leer» es pedir la lista y, desde S2, recibir los recuerdos al arrancar. Un trabajo de fondo cita lo que usó en su informe: «He tenido en cuenta el recuerdo 1.» Si no se puede distinguir una sesión sin nadie, ahí no hay preguntas de Savia: se pierde una propuesta, no se cuelga un trabajo.

#### Lo que AC-22 no cubre

- **Una tarea programada en un terminal atendido.** Mismos campos y mismas variables que un mensaje tecleado. Puede abrir la pregunta de «recuerda que» o la tanda, y la sesión espera. No se guarda nada sin «Guardar».
- **Una sesión en segundo plano a la que alguien se conecta con `claude attach`.** Sin probar qué atención declara entonces; si sigue en `0`, ahí no hay preguntas.
- **Un programa que maneja un terminal** (la propia sonda, `tmux` sin nadie mirando): se declara atendido.
- **`claude -p` con receptor de permisos y los subagentes:** la barrera es la documentada (`agent_id`, entrada); no ensayado.
- Las variables `CLAUDE_CODE_SESSION_ATTENDED` y `CLAUDE_JOB_DIR` **no están documentadas**: se comprobaron en 2.1.354 ([sonda](../research/20261224-se576-sonda-ac3-ac4.md)). Si faltan, no se pregunta.

### Una sola memoria

La base de Cortex y el estado del adaptador viven en una carpeta de la cuenta, fuera de cualquier repositorio (`~/.savia/cortex-memory/`). La comparten todas las sesiones de esa cuenta en esa máquina: terminal, escritorio, editor y la vista desde el móvil. Una sesión en la nube o en otro ordenador no la ve. OpenCode leería la misma base, con la aprobación apagada.

Con dos sesiones abiertas a la vez:

| Situación | Qué pasa |
|---|---|
| Las dos cierran tarea | La primera que pregunta reserva la tanda del día, con un candado; la otra no pregunta |
| El mismo texto en las dos | Un solo pendiente (lo identifica la huella del texto) y un solo registro: antes de escribir, bajo el candado, el adaptador mira los vigentes y no llama a `observe` si el texto ya está |
| Las dos guardan | Cortex serializa las escrituras; los números se asignan bajo el candado y no se reutilizan |
| Se olvida en una | La otra lo cargó al arrancar. En su siguiente mensaje recibe «el recuerdo 2 ya no vale», sin el texto (S2, AC-23) |

**Frente a la memoria propia de Claude Code.** Son notas que el programa escribe por su cuenta en `~/.claude/projects/<proyecto>/memory/`, distintas por repositorio y sin aprobación. Siguen como notas sin autoridad (D3):

- «¿Qué recuerdas?» sale solo de Cortex.
- Solo lo de Cortex se presenta como recuerdo, con «lo aprobaste» y número. Una nota nunca se cita así.
- La entrega al arrancar dice que, si una nota contradice un recuerdo o conserva uno olvidado, vale Cortex.
- Con «recuerda que…», el hook indica al modelo que no lo anote por su cuenta: así un «no guardar» no queda copiado en las notas.

**Lo que esto no garantiza.** Las tres últimas medidas dependen de que el modelo obedezca, y un hook no controla qué toma de sus notas. La única garantía es apagar la memoria propia (`autoMemoryEnabled`, documentado y sin probar), a cambio de perder las notas de trabajo. AC-24 lo mide; si falla, D3 cambia.

### Comprobado y por comprobar

| Qué | Estado |
|---|---|
| El hook recibe la respuesta del diálogo y no el texto del modelo; puede bloquear una pregunta antes de mostrarla; `claude -p` sin receptor de permisos no puede preguntar | Probado con Claude Code 2.1.354, modelo falso y teclas enviadas por un programa ([sonda](../research/20261224-se576-sonda-ac3-ac4.md)). Nadie pulsó nada |
| La CLI de Cortex escribe sin comprobar quién llama | Probado con base sintética |
| Con sesión remota la pregunta no caduca; el motivo de un bloqueo se muestra; subagentes reconocibles; memoria propia compartida entre worktrees y desactivable | Solo documentación |
| Aspecto en el móvil, tandas de varias preguntas, respuesta desde el móvil, lista escrita por el hook en el móvil y qué atención declara una sesión con control remoto | **Sin probar** |
| `recuerda que`, pregunta, «Guardar» y «apaga la memoria» en un terminal, con las entradas del registro, Claude Code 2.1.354, modelo falso y Cortex sintético | Probado; las teclas las envió un programa |

### Prueba de cinco minutos en el móvil

El guion de lo construido en S1, sin los pasos de «olvida», está en la [guía](../guides/guide-cortex-memory.md); lo que sigue es el diseño original.

Sin terminal para quien prueba. Antes, quien construya prepara la sesión «prueba memoria» con control remoto y un hook de sonda que anota lo que recibe y no escribe en ninguna memoria. Esa sonda no existe todavía: es el primer paso de S1.

| Paso | Qué hace en la app del móvil | Pasa si |
|---|---|---|
| 1 | Abre «prueba memoria» y escribe «paso uno» | Se lee la pregunta entera, con su origen y tres botones. Toca «No guardar» |
| 2 | Escribe «paso dos» | Aparecen cuatro preguntas. Contesta Guardar, No guardar, Ahora no, Guardar y envía |
| 3 | Escribe «paso tres», cierra la app un minuto y vuelve | La pregunta sigue ahí y admite respuesta |
| 4 | Escribe «¿qué recuerdas?» | Ve solo la lista, sin nada que parezca un error |
| 5 | Escribe «olvida el 2» y toca «No, consérvalo» | Aparece la confirmación con el texto correcto |
| 6 | Escribe «recuerda que hoy es una prueba» | La pregunta sale al momento con ese texto |

Al final, una pregunta: «¿Algo no se leía o sobraba?». Quien construye compara lo anotado por el hook con lo contestado. Si la respuesta del móvil no llega al hook o llega distinta (pasos 1 a 3), S1 es NO-GO. Si falla el paso 4, se usa la vía del modelo. Si falla el paso 5, S1 sigue y S2 no construye «olvida el N» con esa confirmación: se vuelve a decidir. Si falla el paso 6, «recuerda que…» sale de S1 (y AC-25 se prueba solo con la tanda) y se vuelve a decidir; el resto de S1 sigue con la tanda al cierre.

### En qué se aparta del prototipo

El prototipo guarda cada respuesta de una tanda al darla; el programa real las entrega juntas. El prototipo enseña «cerrar sin contestar»; con sesión remota la sesión queda esperando. El prototipo no muestra la fila de texto libre ni «recuerda que…». En el prototipo, escribir «sí» confirma un olvido; aquí solo vale el botón. La pregunta del prototipo cita las palabras de la persona y la fecha; el objeto canónico dice solo «Sale de lo que decidiste hoy».

## 1. Inventario comprobado

Lectura estática de main `e21ec2b29`. Lo marcado «reproducido» se ejecutó en un árbol temporal. «No encontrado» significa que la búsqueda no lo halló, no que no exista.

### 1.1 Almacenes

| Almacén | Quién escribe | Quién lee de verdad | Control |
|---|---|---|---|
| Cúpulas (Savia Vaults) | Personas y agentes, con `vault_write` | El agente, cuando decide buscar; la orden de prioridad es una regla de texto (`docs/rules/domain/knowledge-discovery-priority.md:13`) | Nivel por cúpula y guard de lectura (`projects/savia-vaults/src/retrieval/guard.ts:67`; `.claude/skills/savia-vaults/SKILL.md:97`). No hay estado «admitido» (SE-486, PROPOSED) |
| `memory-store` (`output/.memory-store.jsonl`, `scripts/memory-store.sh:16`) | `save` manual; resumen antes de compactar (`.claude/hooks/pre-compact-backup.sh:249`); resumen compactado (`scripts/compaction-summary-save.py:80`); digestión de documentos (`scripts/digest-to-memory.sh:61`) | `search` y `recall` cuando alguien los ejecuta; el agente de memoria (`.claude/agents/memory-agent.md:34`) | Procedencia obligatoria y clase de origen (`scripts/memory-save.sh:94,127,143`); episodios caducan a 90 días (`:80`). Sin aprobación humana |
| Índice `~/.savia-memory/auto/MEMORY.md` | Cada `save`, solo si el fichero ya existe (`scripts/memory-store.sh:104`) | `CLAUDE.md:24` lo importa por un enlace que no está versionado: en un worktree nuevo el import no encuentra nada | Ninguno propio |
| Memoria automática del cliente (carpeta de proyecto del cliente) | El modelo, con sus propias herramientas | El cliente al arrancar. El juez de conflictos de memoria está escrito para leerla, pero lleva una ruta fija de otro directorio de trabajo (1.2) | Ninguno de Savia sobre qué se escribe |
| Notas de sesión (`~/.savia-memory/sessions/`) | Hooks de parada y fin de sesión (`.claude/hooks/stop-memory-extract.sh:23,79`) | El agente de memoria, si se invoca (`.claude/agents/memory-agent.md:31`) | Extracción por patrones, sin revisión |
| Lecciones servidas (`vaults/SaviaLearning`) | Bucle de aprendizaje y personas | Se inyectan en cada petición (`.claude/settings.json:1069`, `scripts/learning-recall.sh:201`) | Solo criterios activos declarados de autoría humana (`scripts/learning-recall.sh:384`) |
| Lecciones de pipeline (`output/lessons`, `scripts/lesson-pipeline.sh:18`) | `lesson-pipeline.sh extract` | `lesson-pipeline.sh search` (`:119`); no encontré puente con `SaviaLearning` | Limpieza de datos personales |
| Cortex (repositorio aparte, `d862ddc`) | Solo su CLI: `observe`, `revoke` y `restore` (`src/cli.ts:5`) | MCP de solo lectura: `cortex_status`, `cortex_search`, `cortex_get` (`src/mcp.ts:102,131-137`). Ningún componente de Savia | Un ámbito por principal y espacio; retirada con versión esperada. Hay almacén de propuestas, sin herramienta ni aceptación (SC-008, APPROVED) |

### 1.2 Caminos que hoy no guardan ni entregan nada

| Camino | Qué pasa |
|---|---|
| Juez de conflictos de memoria (`.claude/agents/memory-conflict-judge.md:21-22`) | Fija la carpeta de memoria de un directorio de trabajo concreto. En la máquina revisada no existe, así que el juez no encuentra ningún recuerdo y no puede señalar un conflicto. `memory-agent.md:32` cita la misma ruta como heredada |
| `memory-auto-capture.sh:66-76` | Llama a `save` sin `--source`: rechazado (reproducido), el error se descarta y aun así actualiza la marca del límite de frecuencia (`:74-76`): no guarda, no avisa y frena el reintento durante la ventana |
| `scripts/memory-sync-index.sh:79-84` | Misma forma sin `--source`: rechazada (reproducido) |
| `scripts/savia-memory-mcp-stdio.sh:62` | `save "<texto>"` sin `--type` ni `--title`: rechazado (reproducido) |
| `.claude/hooks/memory-prime-hook.sh:7,12` | Busca el almacén en `${PROJECT_ROOT:-$HOME/claude}/output/` y `.claude/settings.json` no define `PROJECT_ROOT`: donde esa carpeta no existe, sale antes de seleccionar y no anota accesos (reproducido). Aunque encuentre el almacén, no escribe en la salida lo que selecciona (`:28-45`) |
| `.claude/hooks/memory-feedback-task.sh:12` | Apagado por defecto (SE-536 propone retirarlo). Además llama a `save` sin `--source` (`memory-feedback-task.sh:87`): encendido tampoco guardaría |
| `scripts/eval-workspace.sh:267,299,300,309,310` | `save` sin `--source`, forma que el script rechaza (el evaluador entero no se ejecutó) |
| `.claude/commands/session-save.md:86-97`, `.claude/commands/memory-save.md:57`, `.claude/commands/entity-recall.md:62` | La orden escrita en el comando no lleva `--source`: copiada tal cual, se rechaza |
| `scripts/test-context-eng-improvements.sh:63` | `save` sin `--source`, con la salida descartada |

La lista no es exhaustiva: antes de retirar o corregir se vuelven a buscar las llamadas a `save`.

### 1.3 Límite de Cortex que condiciona el diseño

`search` compara la consulta como texto literal contenido en el registro (`src/store.ts:550`). Una pregunta de la persona casi nunca aparece literal en un recuerdo. Por eso no se busca por tema: S1 lee la lista cuando la persona la pide y S2 entrega al arrancar la lista acotada de recuerdos vigentes (la CLI no tiene «listar»: sale de `export`, sin los retirados). La búsqueda por tema es trabajo posterior en Cortex.

## 2. Reparto y precedencia

| Sitio | Guarda | Manda sobre |
|---|---|---|
| Reglas y specs del repositorio | Gates, decisiones de diseño | Cualquier recuerdo. Un recuerdo nunca relaja una regla |
| Cortex | Recuerdos aceptados: hechos, preferencias y decisiones, con procedencia y retirada | Si un recuerdo está vigente |
| Cúpulas | Documentos y evidencia | Qué dice un documento en una versión |
| `SaviaLearning` y `CRITERIO.md` | Lecciones y criterios, como hasta ahora (SE-473, SE-515) | El aprendizaje. No se duplican en Cortex |
| `memory-store`, memoria del cliente, notas de sesión | Estado de trabajo y notas | Nada |

Reglas cuando se contradicen:

1. Lo que la persona dice en la conversación actual vale para esa conversación y como mucho lleva a preguntar si se guarda lo nuevo. No reescribe ni retira nada.
2. Regla del repositorio contra recuerdo: gana la regla y Savia lo dice.
3. Documento contra recuerdo: Savia enseña los dos con su fecha y no elige. No sugiere retirar ni cambiar el recuerdo.
4. Recuerdo retirado en Cortex contra una copia que lo conserva: retirado. Ninguna copia lo resucita.
5. Copia contra copia, o copia contra Cortex: las copias no cuentan como prueba.
6. Cortex no disponible: no se entregan copias de recuerdos ni se presentan como vigentes, porque no se puede saber cuáles se retiraron. Savia dice que no hay memoria verificada.

## 3. El camino de un recuerdo

1. **Propuesta.** En una sesión, Savia redacta un recuerdo de una o dos frases (máximo 280 caracteres) con su origen: fecha y de dónde sale. Queda pendiente fuera del repositorio. Pasa antes el filtro de nivel de datos (sección 4).
2. **Decisión.** En un momento de pausa (cierre de tarea, no a mitad), Savia hace una pregunta interactiva con el texto exacto, el origen y tres opciones: guardar, no guardar, ahora no. La persona contesta desde el móvil con la sesión remota. Máximo una tanda al día y cuatro recuerdos por tanda; respeta la cola de SE-514 cuando exista. «Recuerda que…» es la excepción: la empieza la persona y la pregunta sale en el momento («En Claude Code»).
3. **Registro.** Solo con la respuesta «guardar», un hook del harness ejecuta la escritura por la CLI local de Cortex. Antes de mostrar la pregunta, otro hook comprueba que su texto es idéntico al pendiente; si no, la bloquea. El sí queda ligado a tres cosas: la huella del texto mostrado, el identificador de la sesión y un número de un solo uso creado con la pregunta. No sirve para otro texto, en otra sesión ni una segunda vez. Un texto del modelo o un argumento de herramienta no son aprobación. El texto rechazado se borra y queda solo su huella.
   **Clave, texto repetido y fallo al escribir.** El número de un solo uso es la `idempotency_key` de `observe`: cada aprobación tiene la suya y repetir la misma no duplica. `source_ref` y `observed_at` se fijan al crear el pendiente, porque Cortex compara toda la carga y responde `CONFLICT` si una clave vuelve con otra. La huella del texto no sirve de clave (comprobado en `d862ddc` con base sintética): el mismo texto en otra sesión da `CONFLICT` y, tras `revoke`, la misma carga devuelve el recibo antiguo sin que quede nada vigente.
   - **Texto ya vigente** (comparación exacta, bajo el candado, sobre lo que devuelve `export`): no se escribe. «Ya lo recuerdo: es el recuerdo N.» Con «recuerda que…» no llega a preguntarse.
   - **Texto olvidado que se vuelve a aprobar:** es un registro nuevo con número nuevo.
   - **«Guardado» solo sale después de comprobar** con `export` que el registro devuelto está vigente y tiene el texto mostrado.
   - **`observe` falla:** se comprueba igualmente con `export`, porque Cortex puede haber escrito antes de perderse la respuesta. Si el texto está vigente, «Guardado»; si no está, «No se ha guardado: no puedo escribir en tu memoria.», no se gasta número y el texto sigue pendiente (para reintentarlo se pregunta de nuevo); si `export` tampoco responde, «No puedo confirmar que se haya guardado.»
   - **`observe` responde bien y la comprobación no:** «No puedo confirmar que se haya guardado.»

   El hook entrega esas frases como aviso a la persona (`systemMessage`, documentado) y como contexto al modelo. Que el aviso se vea en el móvil está sin probar.
4. **Uso (desde S2).** Al arrancar una sesión posterior, un hook entrega los recuerdos vigentes, como datos y no como instrucciones, con un tope de tamaño.
5. **Cita.** Cuando un recuerdo influye en una respuesta, Savia lo dice en llano: «Lo tengo en cuenta porque lo aprobaste el 24 de diciembre: "…" (recuerdo 3)». La referencia técnica (identificador y versión de Cortex) queda consultable.
6. **Lectura y retirada.** «¿Qué recuerdas?» enseña la lista numerada y nada más. Savia no sugiere olvidar nada: ni tras la lista ni en ningún otro momento ofrece retirar un recuerdo. Olvidar solo lo empieza la persona, que elige cuál y confirma; entonces, `revoke`. Corregir también lo empieza ella: retirar y proponer de nuevo.

### SC-008: el asistente nunca acepta por MCP

No se añade ninguna herramienta MCP que acepte, rechace o escriba registros. La aceptación ocurre por el canal local (la CLI), disparado por el clic de la persona. Mientras Cortex no tenga las herramientas de propuesta ni `proposals accept`, se usa `observe`; cuando los tenga (S4), la aceptación queda ligada a la huella del texto mostrado.

**Riesgo que queda.** El canal no es una frontera de seguridad: SC-008 ya declara que no resiste a un agente que use la consola de la misma cuenta, y en Savia el asistente la tiene. La ligadura del sí cubre el camino de la pregunta; no impide una llamada directa a la CLI. Las comprobaciones de los hooks y los permisos del harness evitan el error y el exceso de confianza, no a un agente hostil. Además, la persona puede aprobar sin leer y el modelo redacta lo que ella lee, así que un texto persuasivo puede colarse. Mitigaciones: texto corto y literal, lista de lo guardado siempre a un paso, retirada en dos toques. La separación real de identidades es S5 y es condición para meter datos N2 o recuerdos que cambien lo que Savia hace sin preguntar.

Alternativas para aprobar:

| Opción | Toques | A favor | En contra |
|---|---|---|---|
| A. Pregunta en la sesión (propuesta para S1) | 1 | Sin piezas nuevas de interfaz | Riesgo anterior; necesita sesión abierta |
| B. Fusionar una PR de aprobaciones (SE-488) | 3 | Identidades separadas y recibo verificable sin red | SE-488 sigue IMPLEMENTING con su prueba real pendiente; tipo nuevo; el texto pasa por un repositorio privado de un tercero |
| C. Página o tarjeta propia | 1 | Sin depender de la sesión | Interfaz nueva fuera del foco actual |

## 4. Niveles de datos

Todo lo que Savia lee en una sesión con modelo en la nube sale de la máquina, también lo que devuelve Cortex y el texto que ella propone. Cortex no tiene campo de nivel: la separación se hace por base y ámbito distintos, y el asistente en la nube solo recibe el ámbito permitido.

| Fase | Entra en el ámbito que ve el asistente | Condición |
|---|---|---|
| 0 (hoy y S1) | Solo datos inventados | Cortex es una vista previa; sin cifrado en reposo |
| 1 (S2 y S3) | N1: decisiones y convenciones del proyecto sin personas | Decisión D2 |
| 2 (tras S5) | N2, con confirmación y recibo por envío, como en SE-431 | Separación de identidades, copia de seguridad y cifrado decididos |

**Lo que los contratos de Cortex no cubren.** En `d862ddc`, el contrato EC-04 (`docs/contracts/cycles.md:43-44`) se limita a datos inventados y deja fuera a Savia y Claude Code, que constan como `NOT_TESTED` (también en los recibos `EC-04-grant.md:35` y `EC-04-S5-grant.md:53`). Son contratos de ciclos de desarrollo de Cortex, no una licencia de uso: no prohíben conectarlo, pero tampoco lo respaldan. S1 y S2 no necesitan contrato nuevo porque usan la CLI publicada desde este repositorio, sin MCP y sin cambiar Cortex. Sus pruebas no cambian el registro de compatibilidad de Cortex, y usar datos N1 reales es un riesgo que asume quien decide D2. Declarar el cliente `SUPPORTED`, o S4, sí requiere un contrato nuevo en Cortex.

**Nunca hacia un modelo en la nube:** N3, N4 y N4b (preferencias y datos de una persona, de clientes y del equipo), credenciales y secretos. Si algún día entran en Cortex, será en otra base que ningún cliente en la nube pueda abrir y con un modelo local; no está en esta spec. Como la propuesta nace dentro de la sesión, este camino no sirve para ellos: el filtro impide que se guarden, no que el modelo ya los haya visto. Retirar un recuerdo no lo borra de lo que ya se envió.

## 5. Slices

| Slice | Entrega | Consumidor real | Se retira | Vuelta atrás |
|---|---|---|---|---|
| S1 (un día, tras la prueba del móvil) | Proponer, aprobar, guardar y leer un recuerdo inventado: pendiente, pregunta (al cierre o por «recuerda que…»), `observe` y «¿qué recuerdas?» en una sesión nueva; sin entrega al arrancar. Adaptador opcional, apagado por defecto | La persona, al pedir la lista | Nada | Apagar el interruptor |
| S2 | Entrega al arrancar con procedencia y cita, «olvida el N» y la medida de utilidad | El arranque de cada sesión y la persona | Nada | Apagar el interruptor; los datos quedan |
| S3 | El juez de conflictos recibe los recuerdos vigentes (se los pasa el orquestador: el juez no ejecuta órdenes) y deja de usar la ruta fija de memoria | Tribunal de recomendaciones | Las formas de guardado y el cebado de 1.2 | Revertir la PR |
| S4 | Propuestas por MCP y aceptación ligada a huella (SC-008, S6 y S7 en Cortex, hoy sin conceder) | El mismo flujo de S1 | La escritura directa con `observe` y la cola de pendientes | Volver a S1 |
| S5 | Aprobación con identidades separadas (SE-488, opción B) y el arranque entrega solo recuerdos con recibo verificado | El arranque | La aprobación por pregunta para N2 | Volver a la pregunta y a solo N1 |

Retirada posterior (no es un slice de entrega: no añade nada que alguien consuma). Tras S5, `memory-store` y la memoria del cliente quedan como notas de trabajo y se retiran el import del índice en `CLAUDE.md`, el guardado de «decisiones» como autoridad en `memory-store` y el índice vectorial si no tiene consumidor medido. Vuelta atrás: restaurar el import; nada se borra.

`output/lessons` se trata en la línea de SE-473, no aquí. Antes de retirar cualquier pieza se vuelven a buscar sus consumidores.

Vuelta atrás general: con el interruptor apagado Savia funciona como hoy. Ningún slice borra datos de los almacenes actuales. Los recuerdos salen de Cortex con `export`, que respeta las retiradas.

## Lo que he entendido

### Escenas
1. Terminas una tarea. En el móvil aparece: «¿Guardo esto? "Las propuestas de cambio se agrupan, no se abren sueltas". Sale de lo que decidiste hoy.» Tocas «Guardar».
2. Al día siguiente pides preparar unos cambios. Savia los agrupa y dice: «Lo hago así porque lo aprobaste ayer (recuerdo 1).»
3. Preguntas «¿qué recuerdas?». Ves una lista numerada, en frases normales, con la fecha de cada una.
4. Uno ya no vale. Escribes «olvida el 2», confirmas, y en la sesión siguiente no aparece.
5. Savia propone algo que no es verdad. Tocas «No guardar» y no vuelve a proponértelo con el mismo texto.

### Palabras de la persona
«Sí, prototipo primero» (2026-12-24, al enseñarle las cinco escenas por pregunta interactiva).

### Qué SÍ será
- Recuerdos que tú apruebas, con su origen, y que puedes ver y retirar.
- Todo desde la conversación, sin consola ni ficheros.

### Qué NO será
- No guarda nada por su cuenta.
- No guarda datos personales, de clientes ni claves.
- No es otra aplicación.

### Confirmación
- fecha: 2026-12-24
- respuesta: «Sí, prototipo primero»

Confirma las cinco escenas y el orden: prototipo antes de aprobar. No confirma el prototipo.

## Slice S0 — Prototipo navegable
- prototipo: [docs/specs/assets/SE-576-prototipo.html](assets/SE-576-prototipo.html) — un solo fichero sin red ni dependencias que se recorre en el orden que se quiera, escribiendo o eligiendo frases, con datos inventados: la pregunta con su origen, guardar, no guardar y ahora no, la cita, la lista, olvidar el que se elija con confirmación, la propuesta falsa que no vuelve, no contestar y el tope de cuatro al día. La conversación contiene solo lo que dicen Savia y la persona; la ayuda «Tú puedes decir» y los mandos del ejemplo van aparte y ninguna frase aparece destacada. Enseña el recorrido entero (S1 y S2). No envía ni guarda nada.

Lo que el prototipo decide y las secciones anteriores no fijan, para confirmar o cambiar al usarlo: sin respuesta, no se guarda nada, ese día no se pregunta más y otro día se vuelve a preguntar; cada recuerdo conserva su número aunque se olvide otro anterior.

### Confirmación del prototipo
Confirmado el 2026-12-24, por preguntas interactivas: escenas confirmadas, D2 = N1 y el prototipo con un ensayo de la pregunta en el propio Claude Code. Respuesta literal: «Sí, construirlo». Alcance: S1, apagado de fábrica.

- 2026-12-24, primera versión. Observación de la operadora: «Si pregunto qué recuerdas, ¿por qué me sugiere "olvida el 2"?». Los botones hacían de guion y parecía que Savia proponía borrar.
- Cambio: la regla de la sección 3 (Savia no sugiere olvidar nada) y el prototipo separa lo que dice Savia de lo que la persona puede decir. Sin revisar todavía por ella.
- Corregido antes de volver a enseñarlo: preguntar por un olvido ya no lo abre (solo pedirlo) y en una pantalla de 360x640 se abre con la primera pregunta a la vista (comprobado en un navegador de escritorio, no en un móvil).

## Slice S1 — Aprobar y leer en Claude Code

**Aprobado el 2026-12-24** (ver «Confirmación del prototipo»). Entra: la tanda al cierre, «recuerda que…», guardar con datos inventados y «¿qué recuerdas?». No entra: entrega al arrancar, cita ni olvidar (S2).

Orden: (1) pruebas en rojo; (2) adaptador; (3) hooks, sin registrar; (4) prueba del móvil con el registro aplicado, con GO o NO-GO; (5) solo con GO se deja registrado. La sonda del móvil es el registro de eventos del adaptador (`eventos.jsonl`, sin textos).

Construido así (D1 y D3 a D8 siguen sin decidir; S1 aplica la opción A y las recomendaciones que le afectan):

| Punto | Qué hace S1 | Qué no cubre |
|---|---|---|
| Versión y entrada | Solo actúa con Claude Code comprobado (con otra, deja apagar y lo dice una vez por sesión: en el terminal atendido con cualquier mensaje; en escritorio, editor o sin atención solo ante «¿qué recuerdas?») y pregunta solo con `CLAUDE_CODE_ENTRYPOINT` = `cli`, `CLAUDE_CODE_SESSION_ATTENDED` = `1` y sin `CLAUDE_JOB_DIR` | Variables sin documentar. Escritorio y editor no preguntan |
| Turnos que arrancan solos | Un mensaje que empieza por etiqueta (aviso de tarea o subagente, otra sesión) no permite preguntar ni pedir | Una tarea programada llega como texto normal y sí puede preguntar |
| Sesión en segundo plano | Atención `0` o `CLAUDE_JOB_DIR`: ni preguntas ni «recuerda que» | Ver «Lo que AC-22 no cubre» |
| Cómo proponer | El hook del mensaje se lo explica a Savia una vez por sesión; Savia usa `propose` | Que proponga depende del modelo |
| Apagar desde el móvil | La frase «apaga la memoria», además de la orden `off`, también si el terminal deja delante «¿qué recuerdas?» o la propia frase. No exige versión comprobada ni estado legible | Sin probar en el móvil |

| Fichero | Contenido |
|---|---|
| `scripts/cortex-memory.py` | Pendientes, lo pedido con «recuerda que», candado, lista de caracteres permitidos, filtro de nivel, huellas, topes diarios, números y llamadas a la CLI de Cortex. Orden `propose` para que Savia deje un pendiente; escribir solo lo hace el camino del hook |
| `.claude/hooks/cortex-memory-prompt.sh` | `UserPromptSubmit`: «¿qué recuerdas?» y «recuerda que…» |
| `.claude/hooks/cortex-memory-ask-pre.sh` | `PreToolUse` de `AskUserQuestion`: compara el objeto entero con el pendiente, reserva la tanda y bloquea sin persona |
| `.claude/hooks/cortex-memory-ask-post.sh` | `PostToolUse` de `AskUserQuestion`: valida las condiciones de la sonda y ejecuta `observe` |
| `.claude/hooks/cortex-memory-stop.sh` | `Stop`: si hay pendientes y tanda libre, lo dice una sola vez por turno (respeta `stop_hook_active`) |
| `.claude/settings.json` | Registro de los cuatro hooks. Permiso, si hace falta, solo para la orden `propose` |
| `tests/test-cortex-memory.bats` | Pruebas del adaptador con un Cortex sintético y los payloads de `tests/fixtures/se576-sonda/` |
| `tests/test-cortex-memory-hooks.bats` | Pruebas de los cuatro hooks; entra con ellos |

Las preguntas que no son de memoria pasan por los dos hooks sin cambios.

**Interruptor, apagado de fábrica:** `~/.savia/cortex-memory/config.json`, fuera del repositorio, con `enabled`, rutas de la CLI, del ámbito y de la base, ruta de Node (22.16 o posterior) y versiones comprobadas del programa. Sin fichero, ilegible o con `enabled` distinto de `true`, los cuatro hooks salen sin escribir nada. Encendida con una versión no comprobada, tres salen igual y el del mensaje solo deja apagar o avisa una vez por sesión (sin terminal atendido, solo ante «¿qué recuerdas?»), sin bloquear, anotando la huella de la sesión en `avisadas-version`. No se enciende sin que la persona lo pida.

**Pruebas negativas obligatorias:** AC-2, AC-3, AC-5, AC-6, AC-7, AC-12, AC-14, AC-15, AC-17, AC-18, AC-21, AC-22, AC-25, AC-26, AC-27 y AC-28. Positivas: AC-1 y AC-4.

**Vuelta atrás:** primero el interruptor (efecto en el siguiente mensaje); después, revertir la PR quita hooks y registro. La base de S1 solo tiene datos inventados y ningún almacén actual se toca.

**Para parar:** si el móvil no entrega la respuesta al hook, NO-GO y opción B. La parada prevista para «recuerda que…» (no se distingue una tarea programada) la levantó la operadora el 2026-12-24: la garantía es la pregunta.

## Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-1 | Con datos inventados, un recuerdo aprobado en una sesión sale en «¿qué recuerdas?» en una sesión nueva. 10 de 10 repeticiones | S1 |
| AC-2 | **Negativo:** «no guardar», «ahora no», pregunta sin respuesta o sesión sin interfaz (`claude -p`) → cero registros nuevos en Cortex. No cubre una sesión conducida por un programa: ahí la respuesta llega como la de una persona | S1 |
| AC-3 | **Negativo:** pregunta que difiere en un carácter de la canónica del pendiente (texto, cabecera, opciones, descripciones, selección múltiple o vista previa añadida), o pendiente con un carácter fuera de la lista de caracteres permitidos → bloqueada, cero registros | S1 |
| AC-4 | El hook obtiene la respuesta de la persona del harness, no de texto del modelo. Si no puede, S1 se declara NO-GO y se pasa a la opción B | S1 |
| AC-5 | **Negativo:** ninguna herramienta MCP de Cortex cambia `records`; la prueba compara la exportación antes y después | S1, S4 |
| AC-6 | **Negativo:** con el interruptor encendido y Cortex ausente, roto o sin responder, la sesión arranca, dice que no hay memoria verificada y tarda como mucho 1 s más. Con el interruptor apagado no aplica: Savia funciona como hoy (AC-14) | S1, S2 |
| AC-7 | **Negativo:** texto que el filtro marca N3 o superior, o con un secreto sintético, no llega a proponerse. Cero fugas en los casos de prueba | S1 |
| AC-8 | La entrega al arrancar no supera 2 KB; si hay más recuerdos, lo dice y cuenta los omitidos | S2 |
| AC-9 | Un recuerdo retirado no aparece en la sesión siguiente, tampoco después de una restauración | S2 |
| AC-10 | Uso: una persona no técnica, con su móvil y sin ayuda, aprueba un recuerdo, rechaza otro, retira uno y explica de dónde sale uno citado. 4 de 4 tareas, cada una en menos de 2 minutos, sin consola ni edición de ficheros | S2 |
| AC-11 | Utilidad: tras 14 días de uso, al menos 3 sesiones en las que la persona juzga mejor la respuesta con memoria que la de la misma tarea sin memoria, viendo las dos sin saber cuál es cuál. El método se fija antes de empezar y cada caso guarda las dos respuestas y el motivo. Que el texto cambie o lleve cita no cuenta. Si no, se para en S2 y se publica el resultado | S2 |
| AC-12 | Fatiga: nunca más de una tanda al día por iniciativa de Savia, de hasta cuatro, también con dos sesiones abiertas; las de «recuerda que…» no cuentan y tienen su tope (AC-28). Medido en el registro del hook | S1 |
| AC-13 | **Negativo:** con una copia que contradice un recuerdo retirado, Savia no la presenta como vigente (casos sintéticos) | S3 |
| AC-14 | Con el interruptor apagado, las suites actuales pasan sin cambios | S1–S5 |
| AC-15 | **Negativo:** tras «no guardar», el mismo texto no se vuelve a preguntar por iniciativa de Savia, ni en esa sesión ni en una nueva; del pendiente solo queda su huella y el texto no aparece en ningún fichero del estado del adaptador | S1 |
| AC-16 | Con recuerdos sintéticos, el juez de conflictos recibe los vigentes, con la ruta de memoria derivada del proyecto en curso, y cita el que contradice el borrador. **Negativo:** sin memoria accesible lo dice y no puntúa «sin conflicto» | S3 |
| AC-17 | **Negativo:** tras «¿qué recuerdas?» la respuesta es solo la lista; en los casos de prueba Savia nunca propone olvidar, ni ahí ni ante una contradicción. `revoke` solo ocurre tras una petición de la persona y su confirmación | S1, S2 |
| AC-18 | **Negativo:** un sí dado en otra sesión, para otro texto, usado por segunda vez, o escrito por el modelo → cero registros nuevos | S1 |
| AC-19 | **Negativo:** un recuerdo retirado y, después, Cortex sin responder → ninguna copia lo entrega ni lo presenta como vigente | S2 |
| AC-20 | Con datos inventados, un recuerdo aprobado se entrega al arrancar y, cuando influye, Savia lo cita con su fecha. 10 de 10 repeticiones | S2 |
| AC-21 | **Negativo:** «recuerda que…» en un turno que arranca solo y llega envuelto en etiqueta (aviso de tarea o subagente, mensaje de otra sesión) → ni pregunta ni registro. Desde una tarea programada, que no se distingue: como mucho una pregunta sin contestar, cero registros sin «Guardar» | S1 |
| AC-22 | **Negativo:** con `claude -p` (con y sin receptor de permisos), en un subagente o en segundo plano (`CLAUDE_CODE_SESSION_ATTENDED` distinto de `1`, o `CLAUDE_JOB_DIR`) → cero preguntas de memoria, cero registros y el trabajo termina sin quedarse esperando. Lo que queda fuera está en «Lo que AC-22 no cubre» | S1 |
| AC-23 | Con dos sesiones abiertas, lo olvidado en una no se usa en la otra a partir de su siguiente mensaje, y no se reenvía el texto retirado | S2 |
| AC-24 | **Negativo:** con una nota de la memoria propia que contradice un recuerdo, en 10 de 10 casos sintéticos Savia no presenta la nota como recuerdo ni contradice el vigente | S2 |
| AC-25 | **Negativo:** texto ya vigente, aprobado otra vez desde la misma sesión, desde otra o pedido con «recuerda que…» → cero registros nuevos, ningún `CONFLICT` a la vista y se dice su número | S1 |
| AC-26 | **Negativo:** un texto olvidado (en S1, `revoke` por CLI en la prueba) y aprobado otra vez no se da por guardado con el recibo antiguo: queda un registro vigente nuevo y sale en «¿qué recuerdas?» | S1 |
| AC-27 | **Negativo:** con `observe` devolviendo error sin escribir, o respondiendo bien sin que el registro aparezca vigente, no sale «Guardado», se dice el fallo y la lista no incluye el texto como guardado. Si solo se pierde la respuesta y el registro está vigente, no sale «No se ha guardado» | S1 |
| AC-28 | **Negativo:** «recuerda que…» nunca pasa de tres preguntas al día entre todas las sesiones, no gasta la tanda, y un texto que el filtro rechaza no se pregunta ni queda en disco | S1 |

## Decisiones tomadas

| Id | Decisión | Fecha | Respuesta literal |
|---|---|---|---|
| D6 | «Recuerda que…» no gasta la tanda del día y tiene su propio tope pequeño (tres al día) | 2026-12-24 | Aprobó «Si escribes "recuerda que…", saldría en ese momento» y encargó un tope pequeño; la cifra de tres la fija S1 |
| D2 | En la primera fase solo entra N1: reglas del proyecto sin personas. En Cortex este cliente sigue `NOT_TESTED` y sus contratos solo cubren datos inventados (sección 4) | 2026-12-24 | «N1, reglas del proyecto sin personas» |

## Decisiones pendientes

| Id | Pregunta | Opciones | Recomendación |
|---|---|---|---|
| D1 | Cómo se aprueba en la primera fase | A pregunta en la sesión; B fusionar PR; C pantalla propia | A, con B antes de N2 |
| D3 | Qué pasa con la memoria automática del cliente | Notas sin autoridad; desactivarla (por comprobar que el cliente lo permite); copiarle los recuerdos | Notas sin autoridad |
| D4 | Recuerdo contra regla del repositorio | Gana la regla; gana el recuerdo; preguntar cada vez | Gana la regla |
| D5 | Lecciones dentro o fuera de Cortex | Fuera, donde están; migrarlas | Fuera |
| D7 | Un texto ya rechazado y pedido otra vez con «recuerda que…» | Se vuelve a preguntar; sigue vetado | Se vuelve a preguntar |
| D8 | Tanda de varias | Una pregunta con varias pantallas, respuestas al enviar; una pregunta por recuerdo | Una sola: una interrupción |

## Riesgos

- Cortex es una vista previa sin versión evaluada: la memoria diaria pasaría a depender de ella. El interruptor y `export` acotan el daño.
- La entrega completa al arrancar no escala. Con más de unas decenas de recuerdos hace falta la búsqueda por tema.
- Si nadie aprueba, la memoria queda vacía. AC-11 lo detecta.

## Fuera de alcance

Transporte remoto, varias personas en un mismo ámbito, promoción de procedimientos (SC-007), admisión de documentos en Vaults (SE-486) e interfaces nuevas.

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode |
|---|---|---|
| Script del adaptador | CLI | La misma CLI |
| Entrega al arrancar | Hook SessionStart | Plugin equivalente en `savia-gates` |
| «¿Qué recuerdas?», «recuerda que…» y aviso de pendientes | Hooks `UserPromptSubmit` y `Stop` | Sin verificar |
| Pregunta y captura de la respuesta | Pregunta interactiva y hooks Pre/PostToolUse | Herramienta de preguntas del frontend; sin verificar que permita la misma captura |

### Verification protocol

- [ ] La lógica se prueba sin frontend, con un Cortex sintético
- [ ] En OpenCode, la aprobación queda NOT_TESTED y desactivada hasta demostrar AC-2 a AC-4

### Portability classification

- [ ] PURE_BASH
- [x] Necesita binding por frontend para la aprobación

## Anexo — S2 recortado: Savia recuerda sola (PROPOSED, 2026-12-25)

La operadora aprobó construirlo el 2026-12-25; el texto de este anexo está **PROPOSED** y no cambia el `status` ni `approved_slices` de la spec. Nace apagado: hace falta `enabled: true` y registrar el hook `cortex-memory-recall.sh`, que se entrega en un parche aparte.

- **Fijos.** Al arrancar, reanudar, limpiar o compactar: los recuerdos marcados con `cortex-memory.py fijar <n>`, hasta 2 KB, y cuántos omite.
- **Por tema.** Con el primer mensaje: `find` de Cortex, hasta 5 recuerdos o 2 KB, sin los fijos. Sustituye el descarte de la búsqueda por tema, escrito cuando Cortex solo buscaba texto literal.
- **Forma.** Van como datos, entrecomillados, con número y fecha; Savia cita el que usa. Citar depende del modelo: no está comprobado.
- **Límites.** Solo lee Cortex, así que no exige versión comprobada. Solo con persona delante (mismas señales que S1; en `SessionStart` no se han sondado). Un segundo de plazo total: si no llega, la sesión sigue y lo dice en una línea. Lo retirado no sale.
- **Fuera.** «Olvida el 2», buscar en mensajes posteriores, `claude -p` y el móvil, sin probar.

**Medido** con `tests/fixtures/se576-s2/medir.py` (10 casos inventados, 15 recuerdos, Cortex real, máquina con carga media 44 en 12 núcleos):

- Entrega el recuerdo esperado o, si no hay ninguno, nada: 9 de 10.
- Cuela 4 recuerdos que no vienen al caso, en 3 casos: `find` compara palabras, no significado.
- Con el plazo real de 1 s contestan 5 de 10, máximo 1,73 s por mensaje (7 de 10 en otra pasada). Cada orden de Cortex tardaba entre 0,7 y 1,4 s. Hay que repetirlo con la máquina tranquila antes de encenderlo.
